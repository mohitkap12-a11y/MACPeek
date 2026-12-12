import Foundation

/// What the running daemon reports about itself, in `status.json`, rewritten every 15 seconds and on every change.
/// `macpeek-agent status` and `doctor` read it; a file older than a minute means the daemon is not running.
public struct AgentStatus: Equatable, Codable, Sendable {
    public var version: String
    public var pid: Int32
    public var startedAt: Date
    public var updatedAt: Date
    public var name: String
    public var fingerprint: String
    /// listening, starting, stopped or failed: why.
    public var listener: String
    public var port: Int?
    /// off, connecting, connected, or the reason it is not.
    public var relay: String
    public var account: String?
    public var workspaceID: String?
    public var connectedConsoles: Int
    public var openTunnels: Int
    public var lastError: String?

    public init(version: String, pid: Int32, startedAt: Date, updatedAt: Date, name: String, fingerprint: String, listener: String,
                port: Int? = nil, relay: String, account: String? = nil, workspaceID: String? = nil, connectedConsoles: Int = 0,
                openTunnels: Int = 0, lastError: String? = nil) {
        self.version = version
        self.pid = pid
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.name = name
        self.fingerprint = fingerprint
        self.listener = listener
        self.port = port
        self.relay = relay
        self.account = account
        self.workspaceID = workspaceID
        self.connectedConsoles = connectedConsoles
        self.openTunnels = openTunnels
        self.lastError = lastError
    }

    public static let staleAfter: TimeInterval = 60

    public func isFresh(now: Date = Date()) -> Bool { now.timeIntervalSince(updatedAt) < Self.staleAfter }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public func save(to url: URL) throws { try writeOwnerOnly(try Self.encoder.encode(self), to: url) }
    public func json() -> String { String(decoding: (try? Self.encoder.encode(self)) ?? Data(), as: UTF8.self) }

    public static func load(from url: URL) -> AgentStatus? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(AgentStatus.self, from: data)
    }
}

/// `macpeek-agent status`, as text. Pure, so it is tested.
public enum StatusReport {
    public struct Input: Sendable {
        public var installed: Bool
        public var serviceLoaded: Bool
        public var status: AgentStatus?
        public var account: String?
        public var name: String
        public var fingerprint: String?
        public var now: Date

        public init(installed: Bool, serviceLoaded: Bool, status: AgentStatus?, account: String?, name: String, fingerprint: String?,
                    now: Date = Date()) {
            self.installed = installed
            self.serviceLoaded = serviceLoaded
            self.status = status
            self.account = account
            self.name = name
            self.fingerprint = fingerprint
            self.now = now
        }
    }

    public static func text(_ input: Input) -> String {
        var rows: [(String, String)] = []
        let running = input.serviceLoaded && (input.status?.isFresh(now: input.now) ?? false)
        let service: String
        if !input.installed { service = "not installed (sudo macpeek-agent install)" }
        else if running, let status = input.status {
            service = "running · pid \(status.pid) · up \(duration(input.now.timeIntervalSince(status.startedAt)))"
        } else if input.serviceLoaded { service = "starting or not responding (macpeek-agent logs)" }
        else { service = "stopped (sudo macpeek-agent start)" }
        rows.append(("Service", service))
        rows.append(("Mac", input.name))
        if let fingerprint = input.fingerprint { rows.append(("Key", fingerprint)) }
        rows.append(("Account", input.account ?? "not added (sudo macpeek-agent login)"))
        if running, let status = input.status {
            rows.append(("Network", status.listener + (status.port.map { " · port \($0)" } ?? "")))
            rows.append(("Relay", status.relay))
            rows.append(("Devices", "\(status.connectedConsoles) connected" + (status.openTunnels > 0 ? " · \(status.openTunnels) tunnels open" : "")))
            rows.append(("Version", status.version))
            if let error = status.lastError { rows.append(("Last error", error)) }
        }
        return table(rows)
    }

    public static func table(_ rows: [(String, String)]) -> String {
        let width = (rows.map(\.0.count).max() ?? 0) + 2
        return rows.map { $0.0.padding(toLength: width, withPad: " ", startingAt: 0) + $0.1 }.joined(separator: "\n")
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86_400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return "\(s / 86_400)d \(s % 86_400 / 3600)h"
    }
}
