import Foundation
import PeekKit

/// What a tool touches, which decides whether MacPeek runs it straight away or asks first.
public enum ToolGroup: String, Codable, CaseIterable, Sendable {
    /// Reads only: ports, processes, CPU, history…
    case read
    /// Changes the Mac: free a port, quit a process, stop a container, a peek's destructive tool.
    case act
    /// Changes MacPeek's own settings, look and Home.
    case settings
    /// Installs, enables or removes peeks.
    case peeks

    public var title: String {
        switch self {
        case .read: return "Read information"
        case .act: return "Change my Mac (free ports, quit processes, stop containers)"
        case .settings: return "Change MacPeek settings, look and Home"
        case .peeks: return "Install and manage peeks"
        }
    }
}

/// One MCP tool.
public struct ControlTool: Equatable, Sendable {
    public var name: String
    public var title: String
    public var description: String
    public var inputSchema: JSONValue
    public var group: ToolGroup
    /// The peek it belongs to, for Settings and the activity log.
    public var peek: String?

    public init(name: String, title: String? = nil, description: String, inputSchema: JSONValue = ["type": "object", "properties": [:]],
                group: ToolGroup, peek: String? = nil) {
        self.name = name
        self.title = title ?? name.replacingOccurrences(of: "_", with: " ").capitalized
        self.description = description
        self.inputSchema = inputSchema
        self.group = group
        self.peek = peek
    }

    /// As MCP `tools/list` describes it.
    public var mcpDescription: JSONValue {
        [
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": [
                "title": .string(title),
                "readOnlyHint": .bool(group == .read),
                "destructiveHint": .bool(group == .act),
                "idempotentHint": .bool(group == .read),
                "openWorldHint": false,
            ],
        ]
    }
}

/// What a tool returns: a sentence and, optionally, structured data.
public struct ToolOutput: Equatable, Sendable {
    public var text: String
    public var data: JSONValue?
    public var isError: Bool

    public init(text: String, data: JSONValue? = nil, isError: Bool = false) {
        self.text = text; self.data = data; self.isError = isError
    }

    public static func failure(_ text: String) -> ToolOutput { ToolOutput(text: text, isError: true) }

    /// Data as pretty JSON text after the sentence, so agents that ignore `structuredContent` still see it.
    public var mcpResult: JSONValue {
        var content: [JSONValue] = [["type": "text", "text": .string(text)]]
        if let data { content.append(["type": "text", "text": .string(data.prettyText)]) }
        var result: [String: JSONValue] = ["content": .array(content), "isError": .bool(isError)]
        if let data {
            if case .object = data { result["structuredContent"] = data } else { result["structuredContent"] = ["result": data] }
        }
        return .object(result)
    }
}

extension JSONValue {
    var prettyText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(decoding: encoder.encode(self), as: UTF8.self)) ?? jsonText
    }
}

/// Provides tools and runs them. The app combines built-in peeks, settings, Home and third-party peeks.
public protocol ToolProvider: Sendable {
    func tools() async -> [ControlTool]
    /// Runs a tool after the policy allowed it. Throw `ToolError` for bad arguments.
    func call(_ name: String, arguments: JSONValue) async throws -> ToolOutput
}

public struct ToolError: Error, Equatable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    public static func missing(_ argument: String) -> ToolError { ToolError("Missing argument: \(argument).") }
}

/// Several providers as one; the first that lists a tool runs it.
public struct CombinedToolProvider: ToolProvider {
    public var providers: [ToolProvider]
    public init(_ providers: [ToolProvider]) { self.providers = providers }

    public func tools() async -> [ControlTool] {
        var all: [ControlTool] = []
        var seen = Set<String>()
        for provider in providers {
            for tool in await provider.tools() where seen.insert(tool.name).inserted { all.append(tool) }
        }
        return all
    }

    public func call(_ name: String, arguments: JSONValue) async throws -> ToolOutput {
        for provider in providers where await provider.tools().contains(where: { $0.name == name }) {
            return try await provider.call(name, arguments: arguments)
        }
        throw ToolError("Unknown tool \(name).")
    }
}
