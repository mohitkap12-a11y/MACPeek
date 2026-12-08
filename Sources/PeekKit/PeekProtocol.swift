import Foundation

/// The protocol MacPeek speaks with a peek's process: JSON-RPC 2.0, one JSON object per line, over the peek's stdin
/// (requests from MacPeek) and stdout (responses). Anything the peek writes to stderr goes to its log in Settings.
///
/// Methods MacPeek calls:
/// - `initialize` `{ "protocolVersion": 1, "host": "MacPeek", "hostVersion": "1.0.0" }` → `{ "protocolVersion": 1 }`
/// - `render` `{ "widget": "status", "size": "m", "surface": "home" }` → `{ "cards": [ … ] }`
/// - `tool` `{ "name": "flush", "arguments": { … } }` → `{ "text": "Done", "cards": [ … ]?, "data": … }`
/// - `shutdown` `{}` → `{}` and the process exits.
public enum PeekProtocol {
    public static let version = 1

    public enum Method: String, Sendable {
        case initialize, render, tool, shutdown
    }

    public enum Surface: String, Codable, Sendable {
        /// A Home widget.
        case home
        /// The peek's own full screen.
        case detail
        /// `peek_preview` from an agent; same as detail.
        case preview
    }

    public struct InitializeParams: Codable, Equatable, Sendable {
        public var protocolVersion: Int
        public var host: String
        public var hostVersion: String
        public init(protocolVersion: Int = PeekProtocol.version, host: String = "MacPeek", hostVersion: String) {
            self.protocolVersion = protocolVersion; self.host = host; self.hostVersion = hostVersion
        }
    }

    public struct InitializeResult: Codable, Equatable, Sendable {
        public var protocolVersion: Int
        public init(protocolVersion: Int = PeekProtocol.version) { self.protocolVersion = protocolVersion }
    }

    public struct RenderParams: Codable, Equatable, Sendable {
        public var widget: String
        public var size: WidgetSize
        public var surface: Surface
        public init(widget: String, size: WidgetSize, surface: Surface) { self.widget = widget; self.size = size; self.surface = surface }
    }

    public struct RenderResult: Codable, Equatable, Sendable {
        public var cards: [PeekCard]
        public init(cards: [PeekCard]) { self.cards = cards }
    }

    public struct ToolParams: Codable, Equatable, Sendable {
        public var name: String
        public var arguments: JSONValue
        public init(name: String, arguments: JSONValue = .object([:])) { self.name = name; self.arguments = arguments }
    }

    public struct ToolResult: Codable, Equatable, Sendable {
        /// What happened, in one sentence. Shown as a toast and returned to agents.
        public var text: String
        public var cards: [PeekCard]?
        /// Structured result for agents.
        public var data: JSONValue?
        public var isError: Bool?
        public init(text: String, cards: [PeekCard]? = nil, data: JSONValue? = nil, isError: Bool? = nil) {
            self.text = text; self.cards = cards; self.data = data; self.isError = isError
        }
    }
}

/// One JSON-RPC 2.0 message on a line. Shared by peeks and by MacPeek's MCP server.
public struct RPCMessage: Codable, Equatable, Sendable {
    public var jsonrpc: String
    public var id: JSONValue?
    public var method: String?
    public var params: JSONValue?
    public var result: JSONValue?
    public var error: RPCError?

    public init(id: JSONValue?, method: String, params: JSONValue? = nil) {
        jsonrpc = "2.0"; self.id = id; self.method = method; self.params = params
    }

    public init(id: JSONValue?, result: JSONValue) {
        jsonrpc = "2.0"; self.id = id; self.result = result
    }

    public init(id: JSONValue?, error: RPCError) {
        jsonrpc = "2.0"; self.id = id; self.error = error
    }

    private enum CodingKeys: String, CodingKey { case jsonrpc, id, method, params, result, error }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        jsonrpc = try container.decodeIfPresent(String.self, forKey: .jsonrpc) ?? "2.0"
        id = try container.decodeIfPresent(JSONValue.self, forKey: .id)
        method = try container.decodeIfPresent(String.self, forKey: .method)
        params = try container.decodeIfPresent(JSONValue.self, forKey: .params)
        result = try container.decodeIfPresent(JSONValue.self, forKey: .result)
        error = try container.decodeIfPresent(RPCError.self, forKey: .error)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(jsonrpc, forKey: .jsonrpc)
        if let id { try container.encode(id, forKey: .id) }
        try container.encodeIfPresent(method, forKey: .method)
        try container.encodeIfPresent(params, forKey: .params)
        if method == nil && error == nil { try container.encode(result ?? .null, forKey: .result) }
        try container.encodeIfPresent(error, forKey: .error)
    }

    /// A request or notification (has a method).
    public var isRequest: Bool { method != nil }
    /// A notification expects no answer.
    public var isNotification: Bool { method != nil && id == nil }

    /// One line of JSON, without the newline.
    public func line() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    public static func parse(_ line: String) throws -> RPCMessage {
        try JSONDecoder().decode(RPCMessage.self, from: Data(line.utf8))
    }

    /// Decodes `params` as `T` (an empty object when absent).
    public func decodeParams<T: Decodable>(_ type: T.Type) throws -> T {
        do {
            return try (params ?? .object([:])).decode(T.self)
        } catch {
            throw RPCError(code: RPCError.invalidParams, message: "Invalid params for \(method ?? "?"): \(error)")
        }
    }

    /// Decodes `result` as `T`, or throws the error the peer sent.
    public func decodeResult<T: Decodable>(_ type: T.Type) throws -> T {
        if let error { throw error }
        do {
            return try (result ?? .null).decode(T.self)
        } catch {
            throw RPCError(code: RPCError.invalidResult, message: "The answer did not match the protocol: \(error)")
        }
    }
}

public struct RPCError: Error, Codable, Equatable, Sendable, CustomStringConvertible {
    public static let parseError = -32700
    public static let invalidRequest = -32600
    public static let methodNotFound = -32601
    public static let invalidParams = -32602
    public static let internalError = -32603
    /// MacPeek's own: the person declined, or a policy refused.
    public static let refused = -32001
    /// MacPeek's own: the peer took too long.
    public static let timedOut = -32002
    /// MacPeek's own: the answer could not be decoded.
    public static let invalidResult = -32003
    /// MacPeek's own: the peek is not running or exited.
    public static let unavailable = -32004

    public var code: Int
    public var message: String
    public var data: JSONValue?

    public init(code: Int, message: String, data: JSONValue? = nil) {
        self.code = code; self.message = message; self.data = data
    }

    public var description: String { message }
}
