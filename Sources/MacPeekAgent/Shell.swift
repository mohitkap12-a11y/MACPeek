#if os(macOS)
import Foundation
import SystemConfiguration

/// Small helpers for running system tools and touching files as the agent's user.
enum Shell {
    struct Result {
        let status: Int32
        let output: String
    }

    /// Runs a tool and waits; never through a shell.
    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return Result(status: -1, output: error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// Replaces this process (logs -f, update).
    static func exec(_ tool: String, _ arguments: [String]) -> Never {
        let argv = ([tool] + arguments).map { strdup($0) } + [nil]
        execv(tool, argv)
        perror(tool)
        exit(1)
    }

    static func launchctl(_ arguments: [String]) -> Result { run("/bin/launchctl", arguments) }

    /// The Mac's name as Sharing settings shows it.
    static var computerName: String {
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String?, !name.isEmpty { return name }
        return ProcessInfo.processInfo.hostName.components(separatedBy: ".").first ?? "Mac"
    }

    /// Gives `path` (and everything under it) to `user`, so the daemon running as that user can write there.
    static func chown(_ path: String, to user: String) {
        guard geteuid() == 0, FileManager.default.fileExists(atPath: path) else { return }
        run("/usr/sbin/chown", ["-R", user, path])
    }

    static func userExists(_ name: String) -> Bool { getpwnam(name) != nil }

    static func homeDirectory(of user: String) -> String? {
        guard let entry = getpwnam(user), let dir = entry.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    static func modeIsPrivate(_ path: String) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let mode = attributes[.posixPermissions] as? NSNumber else { return false }
        return mode.intValue & 0o077 == 0
    }

    static func stderr(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
}
#endif
