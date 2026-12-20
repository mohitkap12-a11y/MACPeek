import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// How a script ended.
public enum ScriptEnd: Equatable, Sendable {
    case exited(Int32)
    case timedOut
    case cancelled
    case couldNotStart(String)
}

/// Runs one script and reports its output as it comes. Tests pass a fake.
public protocol ScriptExecuting: Sendable {
    func run(_ request: RunbookRequest, output: @escaping @Sendable (Data) async -> Void,
             isCancelled: @escaping @Sendable () async -> Bool) async -> ScriptEnd
}

/// Runs scripts with the system shell in their own process group, so a timeout or Stop ends the script and everything
/// it started. Standard input is `/dev/null`; standard output and error share one pipe, so their lines stay in order.
/// On macOS no other file of MacPeek's is inherited (`POSIX_SPAWN_CLOEXEC_DEFAULT`), so a script can't touch the
/// agent's connections.
public struct SystemScriptExecutor: ScriptExecuting {
    /// Homebrew's two places and the system's, because a script started this way gets no login shell's `PATH`.
    public static let path = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
    /// After SIGTERM, how long the script has to end before SIGKILL.
    public static let killGrace: TimeInterval = 3
    /// After the shell exits, how long to keep reading output from what it left running in the background.
    public static let drainGrace: TimeInterval = 2

    public init() {}

    public func run(_ request: RunbookRequest, output: @escaping @Sendable (Data) async -> Void,
                    isCancelled: @escaping @Sendable () async -> Bool) async -> ScriptEnd {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return .couldNotStart("Could not make a pipe for the output.") }
        let readEnd = fds[0], writeEnd = fds[1]

        let environment = Self.environment(for: request)
        let arguments = [request.shell.path, "-c", request.script, request.name]
        let spawned = Self.spawn(path: request.shell.path, arguments: arguments, environment: environment, output: writeEnd)
        close(writeEnd)
        let pid: pid_t
        switch spawned {
        case .failure(let message):
            close(readEnd)
            return .couldNotStart(message)
        case .success(let child):
            pid = child
        }

        _ = fcntl(readEnd, F_SETFL, fcntl(readEnd, F_GETFL) | O_NONBLOCK)
        let deadline = Date().addingTimeInterval(TimeInterval(request.timeout))
        var end: ScriptEnd?
        var exitedAt: Date?
        var stopSentAt: Date?
        var status: Int32 = 0
        var reaped = false
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)

        while true {
            // Read what is there.
            var pollfd = pollfd(fd: readEnd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pollfd, 1, 200)
            var eof = false
            if ready > 0 {
                let count = read(readEnd, &buffer, buffer.count)
                if count > 0 {
                    await output(Data(buffer[0..<count]))
                } else if count == 0 {
                    eof = true
                }
            }
            // Has the shell ended?
            if !reaped {
                let result = waitpid(pid, &status, WNOHANG)
                if result == pid {
                    reaped = true
                    exitedAt = Date()
                }
            }
            if reaped && eof { break }
            if let exitedAt, Date().timeIntervalSince(exitedAt) > Self.drainGrace {
                // The shell is gone but something it started still holds the pipe: end the group and stop reading.
                kill(-pid, SIGKILL)
                break
            }
            // Time limit and Stop.
            if !reaped, stopSentAt == nil {
                if Date() >= deadline {
                    end = .timedOut
                } else if await isCancelled() {
                    end = .cancelled
                }
                if end != nil {
                    kill(-pid, SIGTERM)
                    stopSentAt = Date()
                }
            } else if !reaped, let sent = stopSentAt, Date().timeIntervalSince(sent) > Self.killGrace {
                kill(-pid, SIGKILL)
            }
        }
        close(readEnd)
        if !reaped { waitpid(pid, &status, 0) }
        // Whatever the shell left in its group goes with it.
        kill(-pid, SIGKILL)

        if let end { return end }
        return .exited(Self.exitCode(status))
    }

    static func exitCode(_ status: Int32) -> Int32 {
        let signal = status & 0x7f
        if signal == 0 { return (status >> 8) & 0xff }
        return 128 + signal
    }

    static func environment(for request: RunbookRequest) -> [String] {
        var values = ProcessInfo.processInfo.environment
        values["PATH"] = path
        values["TERM"] = "dumb"
        values["LANG"] = values["LANG"] ?? "en_US.UTF-8"
        values["MACPEEK_RUNBOOK"] = request.name
        values["MACPEEK_RUNBOOK_ID"] = request.runbookID
        values["MACPEEK_RUN_ID"] = request.id
        // Homebrew must never stop to ask or update itself in the middle of a run.
        values["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        values["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        values["NONINTERACTIVE"] = "1"
        return values.map { "\($0.key)=\($0.value)" }
    }

    private enum Spawned { case success(pid_t), failure(String) }

    private static func spawn(path: String, arguments: [String], environment: [String], output: Int32) -> Spawned {
        guard FileManager.default.isExecutableFile(atPath: path) else { return .failure("\(path) is not on this Mac.") }
        #if canImport(Darwin)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        #else
        var actions = posix_spawn_file_actions_t()
        var attributes = posix_spawnattr_t()
        #endif
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, output, 1)
        posix_spawn_file_actions_adddup2(&actions, output, 2)
        #if canImport(Darwin)
        posix_spawn_file_actions_addchdir_np(&actions, FileManager.default.homeDirectoryForCurrentUser.path)
        let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        #else
        posix_spawn_file_actions_addclose(&actions, output)
        let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        #endif
        posix_spawnattr_setflags(&attributes, flags)
        posix_spawnattr_setpgroup(&attributes, 0)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in [SIGTERM, SIGINT, SIGHUP, SIGPIPE, SIGCHLD] { sigaddset(&defaults, signal) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)

        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup($0) } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let result = posix_spawn(&pid, path, &actions, &attributes, &argv, &envp)
        guard result == 0 else { return .failure("Could not start \(path): \(String(cString: strerror(result))).") }
        return .success(pid)
    }
}
