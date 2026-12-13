import Foundation

/// Whether macOS Remote Login (the SSH server, launchd job `com.openssh.sshd`) is on: what SSH from MacPeek Remote and
/// SSH tunnels reach. Read from `launchctl print-disabled system`, which needs no administrator rights and never
/// connects to sshd (a probe connection would start sshd and log a failed login each time). Kept for 30 seconds,
/// since every console asks for capabilities when it connects.
public enum RemoteLogin {
    static let label = "com.openssh.sshd"
    private static let cache = Cache()

    public static func isOn() -> Bool? {
        #if os(macOS)
        return cache.value(maxAge: 30) { parse(launchctlDisabled()) }
        #else
        return nil
        #endif
    }

    /// Reads one line of `launchctl print-disabled system`: `"com.openssh.sshd" => disabled` (macOS 13 and later) or
    /// `=> true` (older: true means disabled). sshd ships disabled, so a missing line means off. Nil: no output at all.
    static func parse(_ output: String?) -> Bool? {
        guard let output, !output.isEmpty else { return nil }
        guard let line = output.split(separator: "\n").first(where: { $0.contains("\"\(label)\"") }) else { return false }
        guard let value = line.components(separatedBy: "=>").last?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        switch value {
        case "enabled", "false": return true
        default: return false
        }
    }

    #if os(macOS)
    private static func launchctlDisabled() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["print-disabled", "system"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
    #endif

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: (value: Bool?, at: Date)?

        func value(maxAge: TimeInterval, read: () -> Bool?) -> Bool? {
            lock.lock()
            defer { lock.unlock() }
            if let stored, Date().timeIntervalSince(stored.at) < maxAge { return stored.value }
            let value = read()
            stored = (value, Date())
            return value
        }
    }
}
