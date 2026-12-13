#if os(macOS)
import Foundation
import Darwin
import AgentServiceKit
import PrivilegedOpsKit

/// `macpeek-agent admin-helper`: the root helper launchd runs while admin installs are on (docs/admin-installs.md).
/// It listens on a socket only the agent's user can open, checks that the program connecting is the installed
/// `macpeek-agent` running as that user, and runs nothing but `PrivilegedOpsKit`'s fixed tasks, after reading the
/// root-only policy file again.
enum AdminHelper {
    static func run(paths: AgentPaths) -> Int32 {
        let log: @Sendable (String) -> Void = { line in
            let stamp = ISO8601DateFormatter().string(from: Date())
            print("\(stamp) [admin] \(line)")
        }
        guard geteuid() == 0 else { log("must run as root (launchd runs it)"); return 77 }
        // A window left by a helper that stopped halfway closes first.
        SudoWindowFile.close()

        // Off, or no valid user: stay idle without a socket, so launchd does not restart it in a loop.
        var policy = AdminPolicy.load(from: paths.adminPolicyFile)
        while policy?.enabled != true || policy.flatMap({ getpwnam($0.user) }) == nil {
            log("admin installs are off; waiting (sudo macpeek-agent set admin-installs on)")
            sleep(60)
            policy = AdminPolicy.load(from: paths.adminPolicyFile)
        }
        guard let policy, let entry = getpwnam(policy.user) else { return 1 }
        let uid = entry.pointee.pw_uid
        let policyFile = paths.adminPolicyFile
        let binary = paths.binary

        let executor = AdminExecutor(
            policy: { Self.trustedPolicy(policyFile) },
            tools: { Self.tools(owner: uid) },
            openSudoWindow: { SudoWindowFile.open(user: $0) },
            closeSudoWindow: { SudoWindowFile.close() },
            runStep: { step, isCancelled in StepProcess.run(step, isCancelled: isCancelled) },
            log: log)
        let server = AdminSocketServer(path: paths.adminSocket, ownerUID: uid,
                                       authorize: { PeerCheck.problem(fd: $0, uid: uid, binary: binary) }, executor: executor)
        do { try server.bind() } catch { log("cannot listen on \(paths.adminSocket): \(error)"); return 1 }
        for sig in [SIGTERM, SIGINT] {
            signal(sig, { _ in
                SudoWindowFile.close()
                exit(0)
            })
        }
        log("listening for \(policy.user) on \(paths.adminSocket)")
        server.serve()
        server.stop()
        return 0
    }

    /// The policy, only from a file root owns and nobody else can write.
    static func trustedPolicy(_ url: URL) -> AdminPolicy? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_uid == 0, info.st_mode & 0o022 == 0, info.st_mode & 0o170000 == 0o100000 else { return nil }
        return AdminPolicy.load(from: url)
    }

    /// Homebrew and npm where they are, only when root or the agent's user owns them and nobody else can change them.
    static func tools(owner: uid_t) -> AdminTools {
        func safe(_ path: String) -> Bool {
            let resolved = (path as NSString).resolvingSymlinksInPath
            var info = stat()
            guard stat(resolved, &info) == 0 else { return false }
            return ExecutableSafety.isSafe(ownerUID: info.st_uid, mode: UInt16(info.st_mode & 0o7777), allowedOwners: [0, owner])
        }
        let brew = AdminTools.brewCandidates.first { FileManager.default.isExecutableFile(atPath: $0) && safe($0) }
        let npm = AdminTools.npmCandidates.first { candidate in
            let node = ((candidate as NSString).deletingLastPathComponent as NSString).appendingPathComponent("node")
            return FileManager.default.isExecutableFile(atPath: candidate) && safe(candidate) && safe(node)
        }
        return AdminTools(brew: brew, npm: npm)
    }
}

/// Who is on the other end of the socket: the agent's user, running the installed `macpeek-agent`.
enum PeerCheck {
    static func problem(fd: Int32, uid: uid_t, binary: String) -> String? {
        var peerUID: uid_t = 0, peerGID: gid_t = 0
        guard getpeereid(fd, &peerUID, &peerGID) == 0 else { return "could not read who connected" }
        guard peerUID == uid else { return "user \(peerUID) is not the agent's user" }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else { return "could not read which process connected" }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "could not read which program connected" }
        let program = (String(cString: buffer) as NSString).resolvingSymlinksInPath
        guard program == (binary as NSString).resolvingSymlinksInPath else { return "\(program) is not \(binary)" }
        return nil
    }
}

/// The sudoers window (`SudoWindow`): checked with `visudo` before it is moved into place, removed afterwards.
enum SudoWindowFile {
    /// sudo skips files in sudoers.d whose name has a dot, so the file being written is never read half-done.
    static let temporary = SudoWindow.path + ".new"

    static func open(user: String) -> String? {
        guard let contents = SudoWindow.contents(user: user) else { return "not a valid user name" }
        close()
        guard FileManager.default.createFile(atPath: temporary, contents: Data(contents.utf8),
                                             attributes: [.posixPermissions: 0o440, .ownerAccountID: 0, .groupOwnerAccountID: 0]) else {
            return "could not write \(temporary)"
        }
        let check = Shell.run("/usr/sbin/visudo", ["-cqf", temporary])
        guard check.status == 0 else { unlink(temporary); return "visudo rejected it" }
        guard rename(temporary, SudoWindow.path) == 0 else { unlink(temporary); return "could not move it into place" }
        return nil
    }

    static func close() {
        unlink(temporary)
        unlink(SudoWindow.path)
    }
}

/// Runs one step: its own environment, input closed, output kept (the last 256 KB), stopped on cancel or timeout.
enum StepProcess {
    static func run(_ step: AdminStep, isCancelled: @escaping @Sendable () -> Bool) -> AdminExecutor.StepOutcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: step.executable)
        process.arguments = step.arguments
        process.environment = step.environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let collected = Collected()
        pipe.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
        do { try process.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return .init(status: -1, output: "Could not start \(step.executable): \(error.localizedDescription)")
        }
        let deadline = Date().addingTimeInterval(step.timeout)
        var stopping: Date?
        while process.isRunning {
            if stopping == nil, isCancelled() || Date() > deadline {
                stopping = Date()
                process.terminate()
            } else if let stopping, Date().timeIntervalSince(stopping) > 10 {
                kill(process.processIdentifier, SIGKILL)
            }
            usleep(200_000)
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        collected.append(pipe.fileHandleForReading.readDataToEndOfFile())
        var output = collected.text
        if Date() > deadline { output += "\nStopped after \(Int(step.timeout / 60)) minutes." }
        return .init(status: process.terminationStatus, output: output)
    }

    final class Collected: @unchecked Sendable {
        private var data = Data()
        private let lock = NSLock()
        func append(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            lock.lock(); defer { lock.unlock() }
            data.append(chunk)
            if data.count > 256 * 1024 { data = data.suffix(256 * 1024) }
        }
        var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
    }
}
#endif
