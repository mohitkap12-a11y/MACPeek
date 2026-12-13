import Foundation

/// What the agent asks its root helper, one JSON line on the helper's Unix socket.
public struct AdminRequest: Equatable, Codable, Sendable {
    public static let currentVersion = 1

    public let version: Int
    public let task: AdminTask
    /// The console that started it, for the helper's log.
    public let requestedBy: String

    public init(version: Int = AdminRequest.currentVersion, task: AdminTask, requestedBy: String) {
        self.version = version
        self.task = task
        self.requestedBy = requestedBy
    }
}

/// How a task ended.
public struct AdminResult: Equatable, Codable, Sendable {
    public let ok: Bool
    /// One sentence for people ("Installed. The Mac needs a restart to finish.").
    public let message: String
    /// The last lines the tool printed, when it failed.
    public let output: String?

    public init(ok: Bool, message: String, output: String? = nil) {
        self.ok = ok
        self.message = message
        self.output = output
    }

    public static func failed(_ message: String, output: String? = nil) -> AdminResult { AdminResult(ok: false, message: message, output: output) }
}

/// What the helper answers: progress lines, then exactly one result. Closing the connection early stops the task.
public enum AdminEvent: Equatable, Codable, Sendable {
    case progress(String)
    case finished(AdminResult)
}

/// Newline-delimited JSON on the helper's socket. Lines are capped so neither side buffers without end.
public enum AdminLine {
    public static let maximumLength = 64 * 1024

    public static func encode<Value: Encodable>(_ value: Value) throws -> Data {
        var data = try JSONEncoder().encode(value)
        data.append(0x0A)
        return data
    }

    /// Takes every complete line out of `buffer`, decoded. Throws when a line is too long or is not `Value`.
    public static func decodeLines<Value: Decodable>(_ type: Value.Type, from buffer: inout Data) throws -> [Value] {
        var values: [Value] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty else { continue }
            values.append(try JSONDecoder().decode(Value.self, from: Data(line)))
        }
        if buffer.count > maximumLength { throw AdminRefusal("A message on the admin socket was too long.") }
        return values
    }
}

/// Runs admin tasks: the agent's client for its root helper, or a fake in tests.
public protocol AdminRunning: Sendable {
    /// Whether admin installs are turned on and the helper is there to run them.
    func isAvailable() async -> Bool
    func run(_ task: AdminTask, requestedBy: String, progress: @escaping @Sendable (String) async -> Void) async -> AdminResult
}

/// The root helper's on/off switch, in a file only root can write (`macpeek-agent set admin-installs on|off`). The helper
/// reads it for every task, so a program running as the agent's user cannot turn admin installs on by editing
/// `agent.json`, which that user owns.
public struct AdminPolicy: Equatable, Codable, Sendable {
    public var enabled: Bool
    /// The only user whose processes may connect, and the one Homebrew runs as.
    public var user: String

    public init(enabled: Bool, user: String) {
        self.enabled = enabled
        self.user = user
    }

    public static func load(from url: URL) -> AdminPolicy? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AdminPolicy.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
