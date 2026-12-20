import Foundation
import RemoteCrypto
import RemoteProtocol

/// What the person at this Mac allows. Everything is off until they turn it on: while `isEnabled` is false MacPeek does
/// not listen, does not advertise itself and connects nowhere.
public struct RemoteSettings: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    /// Lets consoles paired to act free ports and quit processes. Reads are always allowed to paired consoles.
    public var allowActions: Bool
    /// "Allow from anywhere": keeps a connection to the MacPeek Remote relay so devices of this Mac's account reach it
    /// from any network. Off by default, separate from `allowActions`, and only used while the Mac is in an account.
    public var allowFromAnywhere: Bool
    /// "Allow tunnels": which ports of this Mac's `127.0.0.1` devices of the account (with View and act) may open a
    /// tunnel to. Off by default and separate from `allowActions`; turning it on starts with SSH only.
    public var tunnels: TunnelPolicy
    /// "Allow installs": devices of the account (with View and act) may install Homebrew packages, Ollama models and
    /// container images in batches. Off by default and needs `allowActions` too. Never uses an administrator password.
    public var allowInstalls: Bool
    /// "Admin installs": batches may also install macOS updates, and casks and global npm packages that need
    /// administrator rights, through a root helper: the agent's (`sudo macpeek-agent set admin-installs on`) or MacPeek.app's
    /// bundled one (Settings ▸ Remote Management ▸ Allow admin installs, approved by an administrator in System Settings).
    /// Off by default and needs `allowInstalls` and `allowActions` too.
    public var allowAdminInstalls: Bool
    /// "Allow runbooks": devices of the account (with View and act) may run saved scripts on this Mac (MacPeek Remote
    /// Ultra). They run as the user MacPeek runs as, without a terminal or administrator rights, with a time limit, and
    /// each run is logged with the script's fingerprint. Off by default and needs `allowActions` too.
    public var allowRunbooks: Bool

    public init(isEnabled: Bool = false, allowActions: Bool = false, allowFromAnywhere: Bool = false, tunnels: TunnelPolicy = .off,
                allowInstalls: Bool = false, allowAdminInstalls: Bool = false, allowRunbooks: Bool = false) {
        self.isEnabled = isEnabled
        self.allowRunbooks = allowRunbooks
        self.allowActions = allowActions
        self.allowFromAnywhere = allowFromAnywhere
        self.tunnels = tunnels
        self.allowInstalls = allowInstalls
        self.allowAdminInstalls = allowAdminInstalls
    }

    /// Whether a console that may act may start batches with items that need administrator rights.
    public var adminInstallsEffective: Bool { allowActions && allowInstalls && allowAdminInstalls }

    /// Whether a console that may act may run runbooks.
    public var runbooksEffective: Bool { allowActions && allowRunbooks }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, allowActions, allowFromAnywhere, tunnels, allowInstalls, allowAdminInstalls, allowRunbooks
    }

    // Settings saved before the relay existed have no allowFromAnywhere, before tunnels no tunnels, and before batches no
    // allowInstalls: all stay off.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        allowActions = try container.decode(Bool.self, forKey: .allowActions)
        allowFromAnywhere = try container.decodeIfPresent(Bool.self, forKey: .allowFromAnywhere) ?? false
        tunnels = try container.decodeIfPresent(TunnelPolicy.self, forKey: .tunnels) ?? .off
        allowInstalls = try container.decodeIfPresent(Bool.self, forKey: .allowInstalls) ?? false
        allowAdminInstalls = try container.decodeIfPresent(Bool.self, forKey: .allowAdminInstalls) ?? false
        allowRunbooks = try container.decodeIfPresent(Bool.self, forKey: .allowRunbooks) ?? false
    }
}

public enum ConsoleRole: String, Codable, Sendable, CaseIterable {
    case viewOnly
    case viewAndAct

    public var mayAct: Bool { self == .viewAndAct }

    public var label: String {
        switch self {
        case .viewOnly: return "View only"
        case .viewAndAct: return "View and act"
        }
    }
}

/// A console this Mac paired with. Only its public key is stored.
public struct PairedConsole: Identifiable, Equatable, Codable, Sendable {
    public var id: Data { identity.signingKey }
    public let identity: PublicIdentity
    public var role: ConsoleRole
    public let pairedAt: Date
    public var lastConnected: Date?

    public init(identity: PublicIdentity, role: ConsoleRole, pairedAt: Date, lastConnected: Date? = nil) {
        self.identity = identity
        self.role = role
        self.pairedAt = pairedAt
        self.lastConnected = lastConnected
    }
}

/// A device that reached this Mac through its workspace, kept for the person at the Mac to see.
public struct WorkspaceDevice: Identifiable, Equatable, Codable, Sendable {
    public var id: Data { identity.signingKey }
    public let identity: PublicIdentity
    public let memberID: String
    public var lastConnected: Date

    public init(identity: PublicIdentity, memberID: String, lastConnected: Date) {
        self.identity = identity
        self.memberID = memberID
        self.lastConnected = lastConnected
    }
}

/// The workspace (a MacPeek account) this Mac trusts: its pinned key, the access the person at the Mac chose, and the
/// newest revocation list. A Mac belongs to one workspace at a time.
public struct WorkspaceMembership: Equatable, Codable, Sendable {
    public let workspaceID: String
    public let workspaceKey: Data
    /// Whose account this is, for people (the owner's email). Never used for trust.
    public let name: String
    /// The most a device in the workspace may do here; each device gets the lower of this and its member's role.
    public var roleCap: ConsoleRole
    public let joinedAt: Date
    public var revocations: RevocationList?
    public var devices: [WorkspaceDevice]

    public init(workspaceID: String, workspaceKey: Data, name: String, roleCap: ConsoleRole, joinedAt: Date,
                revocations: RevocationList? = nil, devices: [WorkspaceDevice] = []) {
        self.workspaceID = workspaceID
        self.workspaceKey = workspaceKey
        self.name = name
        self.roleCap = roleCap
        self.joinedAt = joinedAt
        self.revocations = revocations
        self.devices = devices
    }

    public var revokedKeys: Set<Data> { Set(revocations?.revokedKeys ?? []) }
    public var revocationSequence: Int { revocations?.sequence ?? 0 }

    /// The access a device with this chain gets on the Mac whose key is `macKey`, or nil if the chain does not hold:
    /// the lower of its member's role, its own access cap (version 2 device certificates, e.g. a read-only AI assistant)
    /// and what the person at the Mac chose. A version 2 device whose Mac scope leaves this Mac out gets nil.
    public func role(for identity: PublicIdentity, chain: WorkspaceChain, macKey: Data) -> ConsoleRole? {
        guard let role = try? chain.verify(workspaceID: workspaceID, workspaceKey: workspaceKey, deviceKey: identity.signingKey,
                                           revoked: revokedKeys, macKey: macKey) else { return nil }
        return role.mayAct ? roleCap : .viewOnly
    }
}

/// Where the agent keeps its account and what happened. The identity's private key is not here: it is in the Keychain.
public protocol AgentStoring: Sendable {
    func loadLog() throws -> ActivityLog
    func saveLog(_ log: ActivityLog) throws
    func loadMembership() throws -> WorkspaceMembership?
    /// Nil removes it.
    func saveMembership(_ membership: WorkspaceMembership?) throws
}

/// JSON files readable only by this user, in MacPeek's Application Support folder.
public struct FileAgentStore: AgentStoring {
    // A path rather than a URL: URL is not Sendable in every Foundation this builds against.
    private let directoryPath: String

    public init(directory: URL) {
        directoryPath = directory.path
    }

    public var directory: URL { URL(fileURLWithPath: directoryPath, isDirectory: true) }
    private var logURL: URL { directory.appendingPathComponent("activity-log.json") }
    private var membershipURL: URL { directory.appendingPathComponent("workspace.json") }

    public func loadLog() throws -> ActivityLog { try load(ActivityLog.self, from: logURL) ?? ActivityLog() }
    public func saveLog(_ log: ActivityLog) throws { try writePrivately(try JSONEncoder().encode(log), to: logURL) }
    public func loadMembership() throws -> WorkspaceMembership? { try load(WorkspaceMembership.self, from: membershipURL) }
    public func saveMembership(_ membership: WorkspaceMembership?) throws {
        guard let membership else {
            if FileManager.default.fileExists(atPath: membershipURL.path) { try FileManager.default.removeItem(at: membershipURL) }
            return
        }
        try writePrivately(try JSONEncoder().encode(membership), to: membershipURL)
    }

    private func load<Value: Decodable>(_ type: Value.Type, from url: URL) throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
    }
}

/// One entry in the activity log: an action a console asked for, or a change to who may connect.
public struct ActivityEntry: Identifiable, Equatable, Codable, Sendable {
    public var id: String { hash }
    public let date: Date
    /// The console's name, or "This Mac" for changes made here.
    public let actor: String
    /// The console's key fingerprint, or nil for changes made here.
    public let actorFingerprint: String?
    public let event: String
    public let outcome: String
    public let previousHash: String
    public let hash: String

    static func digest(date: Date, actor: String, fingerprint: String?, event: String, outcome: String, previous: String) -> String {
        let fields = [String(date.timeIntervalSince1970), actor, fingerprint ?? "", event, outcome, previous]
        return Digest.sha256Hex(Data(fields.joined(separator: "\u{1F}").utf8))
    }
}

/// An append-only log in which each entry includes the hash of the one before, so an edited or removed entry is
/// detectable. The oldest entries are dropped past `limit`; the chain is checked from the first entry kept.
public struct ActivityLog: Equatable, Codable, Sendable {
    public static let limit = 500
    public private(set) var entries: [ActivityEntry] = []

    public init(entries: [ActivityEntry] = []) {
        self.entries = entries
    }

    @discardableResult
    public mutating func append(date: Date = Date(), actor: String, fingerprint: String?, event: String, outcome: String) -> ActivityEntry {
        let previous = entries.last?.hash ?? ""
        let entry = ActivityEntry(date: date, actor: actor, actorFingerprint: fingerprint, event: event, outcome: outcome,
                                  previousHash: previous,
                                  hash: ActivityEntry.digest(date: date, actor: actor, fingerprint: fingerprint, event: event,
                                                             outcome: outcome, previous: previous))
        entries.append(entry)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        return entry
    }

    /// True when every entry's hash matches its contents and links to the one before it.
    public var isIntact: Bool {
        for (index, entry) in entries.enumerated() {
            if index > 0, entry.previousHash != entries[index - 1].hash { return false }
            let expected = ActivityEntry.digest(date: entry.date, actor: entry.actor, fingerprint: entry.actorFingerprint,
                                                event: entry.event, outcome: entry.outcome, previous: entry.previousHash)
            if expected != entry.hash { return false }
        }
        return true
    }
}

/// Writes atomically and leaves the file readable and writable by this user only.
func writePrivately(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}
