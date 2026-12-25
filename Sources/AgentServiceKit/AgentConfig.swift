import Foundation
import RemoteAgent
import RemoteProtocol

/// The headless agent's settings, in `agent.json`. The same switches as MacPeek ▸ Settings ▸ Remote Management, with
/// the same safe defaults: actions, installs and tunnels stay off until an admin turns them on with `macpeek-agent set`.
/// Remote management itself is always on here: running the agent is how a Mac opts in, and `macpeek-agent stop` or
/// `uninstall` is how it opts out.
public struct AgentConfig: Equatable, Codable, Sendable {
    /// The name consoles show. Nil: the Mac's own name.
    public var name: String?
    /// The account the daemon runs as (the installing admin). Files in the data folder belong to it.
    public var user: String?
    public var allowActions: Bool
    public var allowInstalls: Bool
    /// Admin installs: batches may also run what needs administrator rights, through the root helper (docs/admin-installs.md).
    /// This copy is what consoles are told; the helper itself trusts only `AdminPolicy`, in a file only root can write.
    public var allowAdminInstalls: Bool
    /// "Allow runbooks": saved scripts from the account's devices (MacPeek Remote Ultra), run as this agent's user.
    public var allowRunbooks: Bool
    /// "Allow from anywhere": on by default once the Mac is in an account, which is the point of a lab agent. Off keeps
    /// it to the local network.
    public var allowFromAnywhere: Bool
    public var tunnels: TunnelPolicy
    /// Keep 24 hours of vitals and raise alerts, served to the account's consoles like MacPeek's own.
    public var history: Bool
    public var alerts: Bool
    /// Record what was running when something goes wrong (docs/incidents.md), and with it the reason from macOS's crash
    /// and panic reports.
    public var incidents: Bool
    public var crashReports: Bool
    /// Install new versions on its own (daily check, `macpeek-agent update`).
    public var autoUpdate: Bool
    /// Stable, or preview (beta) builds: a hidden developer opt-in, `macpeek-agent set channel preview`.
    public var channel: UpdateChannel

    public init(name: String? = nil, user: String? = nil, allowActions: Bool = false, allowInstalls: Bool = false,
                allowFromAnywhere: Bool = true, tunnels: TunnelPolicy = .off, history: Bool = true, alerts: Bool = true,
                autoUpdate: Bool = true, allowAdminInstalls: Bool = false, allowRunbooks: Bool = false,
                channel: UpdateChannel = .stable, incidents: Bool = true, crashReports: Bool = true) {
        self.name = name
        self.channel = channel
        self.allowRunbooks = allowRunbooks
        self.user = user
        self.allowActions = allowActions
        self.allowInstalls = allowInstalls
        self.allowAdminInstalls = allowAdminInstalls
        self.allowFromAnywhere = allowFromAnywhere
        self.tunnels = tunnels
        self.history = history
        self.alerts = alerts
        self.incidents = incidents
        self.crashReports = crashReports
        self.autoUpdate = autoUpdate
    }

    private enum CodingKeys: String, CodingKey {
        case name, user, allowActions, allowInstalls, allowFromAnywhere, tunnels, history, alerts, autoUpdate, allowAdminInstalls
        case allowRunbooks, channel, incidents, crashReports
    }

    // Missing keys take the defaults, so a file from an older agent still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AgentConfig()
        name = try c.decodeIfPresent(String.self, forKey: .name)
        user = try c.decodeIfPresent(String.self, forKey: .user)
        allowActions = try c.decodeIfPresent(Bool.self, forKey: .allowActions) ?? d.allowActions
        allowInstalls = try c.decodeIfPresent(Bool.self, forKey: .allowInstalls) ?? d.allowInstalls
        allowFromAnywhere = try c.decodeIfPresent(Bool.self, forKey: .allowFromAnywhere) ?? d.allowFromAnywhere
        tunnels = try c.decodeIfPresent(TunnelPolicy.self, forKey: .tunnels) ?? d.tunnels
        history = try c.decodeIfPresent(Bool.self, forKey: .history) ?? d.history
        alerts = try c.decodeIfPresent(Bool.self, forKey: .alerts) ?? d.alerts
        incidents = try c.decodeIfPresent(Bool.self, forKey: .incidents) ?? d.incidents
        crashReports = try c.decodeIfPresent(Bool.self, forKey: .crashReports) ?? d.crashReports
        autoUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoUpdate) ?? d.autoUpdate
        allowAdminInstalls = try c.decodeIfPresent(Bool.self, forKey: .allowAdminInstalls) ?? d.allowAdminInstalls
        allowRunbooks = try c.decodeIfPresent(Bool.self, forKey: .allowRunbooks) ?? d.allowRunbooks
        channel = (try? c.decodeIfPresent(UpdateChannel.self, forKey: .channel)) ?? d.channel
    }

    /// What the agent core enforces.
    public var remoteSettings: RemoteSettings {
        RemoteSettings(isEnabled: true, allowActions: allowActions, allowFromAnywhere: allowFromAnywhere, tunnels: tunnels,
                       allowInstalls: allowInstalls, allowAdminInstalls: allowAdminInstalls, allowRunbooks: allowRunbooks)
    }

    public static func load(from url: URL) throws -> AgentConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return AgentConfig() }
        return try JSONDecoder().decode(AgentConfig.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try writeOwnerOnly(try encoder.encode(self), to: url)
    }

    // MARK: macpeek-agent set

    /// The settings `macpeek-agent set` changes, by the name an admin types.
    public enum Key: String, CaseIterable, Sendable {
        case name, actions, installs, runbooks, anywhere, tunnels, history, alerts, incidents, role
        case crashReports = "crash-reports"
        case autoUpdate = "auto-update"
        case adminInstalls = "admin-installs"

        public var help: String {
            switch self {
            case .name: return "The name consoles show (default: this Mac's name)"
            case .actions: return "on|off  Let the account's devices quit processes, free ports and manage containers"
            case .installs: return "on|off  Let them install Homebrew packages, Ollama models and images (needs actions)"
            case .runbooks: return "on|off  Let them run saved scripts (runbooks) as this agent's user, without admin rights (needs actions)"
            case .anywhere: return "on|off  Reach this Mac from anywhere through the encrypted relay (Ultra)"
            case .tunnels: return "off|ssh|any|PORTS  SSH and port tunnels to this Mac's 127.0.0.1, e.g. 22,3000,5432"
            case .history: return "on|off  Keep 24 hours of vitals for the History tab"
            case .alerts: return "on|off  Raise alerts (runaway processes, memory pressure, heat)"
            case .incidents: return "on|off  Record what was running when memory runs out, the Mac runs hot, an app crashes or the Mac restarts by itself"
            case .crashReports: return "on|off  Add the reason from macOS's crash and panic reports to incidents"
            case .role: return "view|act  The most the account's devices may do here"
            case .autoUpdate: return "on|off  Install new versions of the agent on its own"
            case .adminInstalls: return "on|off  Let installs also run macOS updates, and casks and npm packages that need admin rights (needs installs)"
            }
        }
    }

    public struct InvalidValue: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// Applies `macpeek-agent set KEY VALUE`. `role` is not stored here (it belongs to the account membership): the CLI
    /// handles it, and this returns it parsed.
    @discardableResult
    public mutating func set(_ key: Key, to value: String) throws -> ConsoleRole? {
        switch key {
        case .name:
            let trimmed = value.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            guard trimmed.count <= 64 else { throw InvalidValue(description: "A name has at most 64 characters.") }
            name = trimmed.isEmpty ? nil : trimmed
        case .actions: allowActions = try Self.flag(value)
        case .installs: allowInstalls = try Self.flag(value)
        case .runbooks: allowRunbooks = try Self.flag(value)
        case .anywhere: allowFromAnywhere = try Self.flag(value)
        case .history: history = try Self.flag(value)
        case .alerts: alerts = try Self.flag(value)
        case .incidents: incidents = try Self.flag(value)
        case .crashReports: crashReports = try Self.flag(value)
        case .autoUpdate: autoUpdate = try Self.flag(value)
        case .adminInstalls: allowAdminInstalls = try Self.flag(value)
        case .tunnels: tunnels = try Self.tunnelPolicy(value)
        case .role:
            switch value.lowercased() {
            case "view", "view-only", "viewonly": return .viewOnly
            case "act", "view-and-act", "viewandact": return .viewAndAct
            default: throw InvalidValue(description: "role is view or act.")
            }
        }
        return nil
    }

    static func flag(_ value: String) throws -> Bool {
        switch value.lowercased() {
        case "on", "true", "yes", "1", "enable", "enabled": return true
        case "off", "false", "no", "0", "disable", "disabled": return false
        default: throw InvalidValue(description: "Use on or off (got \"\(value)\").")
        }
    }

    /// `off`, `ssh`, `any`, or ports such as `22,3000` (SSH is always included with ports).
    public static func tunnelPolicy(_ value: String) throws -> TunnelPolicy {
        switch value.lowercased() {
        case "off", "none", "no": return .off
        case "ssh": return .sshOnly
        case "any", "all", "any-port": return TunnelPolicy(mode: .anyPort)
        default:
            guard let ports = TunnelPolicy.parsePorts(value), !ports.isEmpty else {
                throw InvalidValue(description: "tunnels is off, ssh, any or a list of ports such as 22,3000.")
            }
            let others = ports.filter { $0 != TunnelPolicy.sshPort }
            return others.isEmpty ? .sshOnly : TunnelPolicy(mode: .sshAndPorts, ports: others)
        }
    }

    /// `macpeek-agent config`: one line per setting, aligned.
    public func describe(role: ConsoleRole?) -> [(String, String)] {
        func onOff(_ b: Bool) -> String { b ? "on" : "off" }
        return [
            ("name", name ?? "(this Mac's name)"),
            ("actions", onOff(allowActions)),
            ("installs", onOff(allowInstalls) + (allowInstalls && !allowActions ? " (needs actions on)" : "")),
            ("admin-installs", onOff(allowAdminInstalls) + (allowAdminInstalls && !(allowInstalls && allowActions) ? " (needs installs and actions on)" : "")),
            ("runbooks", onOff(allowRunbooks) + (allowRunbooks && !allowActions ? " (needs actions on)" : "")),
            ("anywhere", onOff(allowFromAnywhere)),
            ("tunnels", Self.describe(tunnels)),
            ("role", role.map { $0 == .viewAndAct ? "act" : "view" } ?? "(not in an account)"),
            ("history", onOff(history)),
            ("alerts", onOff(alerts)),
            ("incidents", onOff(incidents)),
            ("crash-reports", onOff(crashReports) + (crashReports && !incidents ? " (needs incidents on)" : "")),
            ("auto-update", onOff(autoUpdate)),
        ] + (channel == .preview ? [("channel", "preview (beta builds)")] : [])
    }

    public static func describe(_ policy: TunnelPolicy) -> String {
        switch policy.mode {
        case .off: return "off"
        case .ssh: return "ssh"
        case .sshAndPorts: return "ssh," + policy.ports.map(String.init).joined(separator: ",")
        case .anyPort: return "any"
        }
    }
}
