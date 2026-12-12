import Foundation

/// Where the headless agent (`macpeek-agent`) keeps everything. One fixed layout, so the installer, the CLI and the
/// daemon always agree, and an admin can find every file:
///
/// | Path | What |
/// |---|---|
/// | `/usr/local/bin/macpeek-agent` | the command and the daemon (one binary) |
/// | `/Library/LaunchDaemons/app.macpeek.agent.plist` | the launchd job: starts at boot, before anyone logs in |
/// | `/Library/Application Support/MacPeek Agent/` | identity key, settings, account, activity log, history (0700) |
/// | `/Library/Logs/MacPeek Agent/agent.log` | the daemon's log |
///
/// `MACPEEK_AGENT_HOME` moves the data and logs elsewhere (development and tests); the service paths stay put.
public struct AgentPaths: Equatable, Sendable {
    public static let label = "app.macpeek.agent"
    public static let commandName = "macpeek-agent"

    public let dataDirectory: String
    public let logDirectory: String
    public let binary: String
    public let launchDaemonPlist: String

    public init(dataDirectory: String, logDirectory: String, binary: String = "/usr/local/bin/macpeek-agent",
                launchDaemonPlist: String = "/Library/LaunchDaemons/\(AgentPaths.label).plist") {
        self.dataDirectory = dataDirectory
        self.logDirectory = logDirectory
        self.binary = binary
        self.launchDaemonPlist = launchDaemonPlist
    }

    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> AgentPaths {
        if let home = environment["MACPEEK_AGENT_HOME"], !home.isEmpty {
            return AgentPaths(dataDirectory: home, logDirectory: (home as NSString).appendingPathComponent("logs"))
        }
        return AgentPaths(dataDirectory: "/Library/Application Support/MacPeek Agent", logDirectory: "/Library/Logs/MacPeek Agent")
    }

    public var data: URL { URL(fileURLWithPath: dataDirectory, isDirectory: true) }
    public var identityFile: URL { data.appendingPathComponent("identity.json") }
    public var configFile: URL { data.appendingPathComponent("agent.json") }
    public var statusFile: URL { data.appendingPathComponent("status.json") }
    public var historyFile: URL { data.appendingPathComponent("history.json") }
    public var alertsFile: URL { data.appendingPathComponent("alerts.json") }
    public var membershipFile: URL { data.appendingPathComponent("workspace.json") }
    public var logFile: String { (logDirectory as NSString).appendingPathComponent("agent.log") }
}

/// Writes `data` atomically, readable only by its owner.
func writeOwnerOnly(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    try data.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}
