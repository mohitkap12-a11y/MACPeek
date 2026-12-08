import Foundation
import PeekKit

/// Per group: run, ask the person in MacPeek each time, or refuse. Edited in Settings → AI & MCP.
public struct ControlPolicy: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case allow, ask, deny
        public var title: String {
            switch self {
            case .allow: return "Allow"
            case .ask: return "Ask each time"
            case .deny: return "Never"
            }
        }
    }

    /// Whether agents can reach MacPeek at all.
    public var enabled: Bool
    public var modes: [ToolGroup: Mode]

    public init(enabled: Bool = true, modes: [ToolGroup: Mode] = ControlPolicy.defaultModes) {
        self.enabled = enabled
        self.modes = modes
    }

    /// Reads allowed; changing the Mac and installing peeks ask; settings allowed.
    public static let defaultModes: [ToolGroup: Mode] = [.read: .allow, .act: .ask, .settings: .allow, .peeks: .ask]

    public func mode(for group: ToolGroup) -> Mode {
        guard enabled else { return .deny }
        return modes[group] ?? Self.defaultModes[group] ?? .ask
    }

    private enum CodingKeys: String, CodingKey { case enabled, modes }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let raw = try container.decodeIfPresent([String: Mode].self, forKey: .modes) ?? [:]
        var modes = Self.defaultModes
        for (key, mode) in raw { if let group = ToolGroup(rawValue: key) { modes[group] = mode } }
        self.modes = modes
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(Dictionary(uniqueKeysWithValues: modes.map { ($0.key.rawValue, $0.value) }), forKey: .modes)
    }
}

/// What MacPeek shows when a tool needs the person's OK.
public struct ApprovalRequest: Equatable, Sendable {
    public var client: String
    public var tool: ControlTool
    public var arguments: JSONValue
    /// "Free port 3000 (node, PID 4123)" when the provider can describe it; otherwise the tool and its arguments.
    public var summary: String

    public init(client: String, tool: ControlTool, arguments: JSONValue, summary: String) {
        self.client = client; self.tool = tool; self.arguments = arguments; self.summary = summary
    }
}

public typealias Approver = @Sendable (ApprovalRequest) async -> Bool
