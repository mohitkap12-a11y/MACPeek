import Foundation
import PeekKit

/// MacPeek's MCP server (Model Context Protocol, JSON-RPC 2.0). One instance per connected agent: it remembers the
/// client's name from `initialize` for approvals and the activity log. Transport-agnostic: feed it lines.
public final class MCPServer: @unchecked Sendable {
    public static let supportedProtocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]
    public static let serverName = "macpeek"

    private let provider: ToolProvider
    private let policy: @Sendable () -> ControlPolicy
    private let approver: Approver
    private let log: ActivityLog
    private let describe: @Sendable (ControlTool, JSONValue) async -> String
    private let version: String
    private let lock = NSLock()
    private var clientName = "An MCP client"

    public init(provider: ToolProvider, version: String, policy: @escaping @Sendable () -> ControlPolicy, approver: @escaping Approver,
                log: ActivityLog,
                describe: @escaping @Sendable (ControlTool, JSONValue) async -> String = { tool, arguments in
                    arguments.objectValue?.isEmpty == false ? "\(tool.title) \(arguments.jsonText)" : tool.title
                }) {
        self.provider = provider
        self.version = version
        self.policy = policy
        self.approver = approver
        self.log = log
        self.describe = describe
    }

    private func setClientName(_ name: String) {
        lock.lock(); clientName = name; lock.unlock()
    }

    public var client: String {
        lock.lock(); defer { lock.unlock() }
        return clientName
    }

    /// Answers one line. Returns nil for notifications.
    public func handle(line: String) async -> String? {
        guard let message = try? RPCMessage.parse(line) else {
            return try? RPCMessage(id: nil, error: RPCError(code: RPCError.parseError, message: "Parse error")).line()
        }
        guard let response = await handle(message) else { return nil }
        return try? response.line()
    }

    public func handle(_ message: RPCMessage) async -> RPCMessage? {
        guard let method = message.method else { return nil }
        if message.isNotification { return nil }
        let id = message.id
        do {
            switch method {
            case "initialize":
                if let name = message.params?["clientInfo"]?["name"]?.stringValue, !name.isEmpty {
                    setClientName(name)
                }
                let requested = message.params?["protocolVersion"]?.stringValue ?? Self.supportedProtocolVersions[0]
                let version = Self.supportedProtocolVersions.contains(requested) ? requested : Self.supportedProtocolVersions[0]
                return RPCMessage(id: id, result: [
                    "protocolVersion": .string(version),
                    "capabilities": ["tools": ["listChanged": false]],
                    "serverInfo": ["name": .string(Self.serverName), "title": "MacPeek", "version": .string(self.version)],
                    "instructions": .string(Self.instructions),
                ])
            case "ping":
                return RPCMessage(id: id, result: [:])
            case "tools/list":
                let tools = await visibleTools()
                return RPCMessage(id: id, result: ["tools": .array(tools.map(\.mcpDescription))])
            case "tools/call":
                guard let name = message.params?["name"]?.stringValue else {
                    throw RPCError(code: RPCError.invalidParams, message: "tools/call needs a name.")
                }
                let arguments = message.params?["arguments"] ?? .object([:])
                return RPCMessage(id: id, result: await call(name, arguments: arguments).mcpResult)
            case "resources/list":
                return RPCMessage(id: id, result: ["resources": []])
            case "prompts/list":
                return RPCMessage(id: id, result: ["prompts": []])
            default:
                throw RPCError(code: RPCError.methodNotFound, message: "MacPeek does not support \(method).")
            }
        } catch let error as RPCError {
            return RPCMessage(id: id, error: error)
        } catch {
            return RPCMessage(id: id, error: RPCError(code: RPCError.internalError, message: error.localizedDescription))
        }
    }

    /// Tools in groups set to Never are not listed.
    func visibleTools() async -> [ControlTool] {
        let policy = self.policy()
        return await provider.tools().filter { policy.mode(for: $0.group) != .deny }
    }

    /// Runs a tool through the policy, the person's approval and the activity log.
    public func call(_ name: String, arguments: JSONValue) async -> ToolOutput {
        let client = self.client
        let shortened = ActivityLog.shorten(arguments)
        func record(_ outcome: ActivityLog.Entry.Outcome, _ message: String) {
            log.append(.init(date: Date(), client: client, tool: name, arguments: shortened, outcome: outcome, message: message))
        }
        guard let tool = await provider.tools().first(where: { $0.name == name }) else {
            return .failure("MacPeek has no tool named \(name). Call tools/list to see what is available.")
        }
        var approved = false
        switch policy().mode(for: tool.group) {
        case .deny:
            let text = policy().enabled
                ? "The person turned off “\(tool.group.title)” for agents in MacPeek → Settings → AI & MCP."
                : "Agents are turned off in MacPeek → Settings → AI & MCP."
            record(.refused, text)
            return .failure(text)
        case .ask:
            let summary = await describe(tool, arguments)
            guard await approver(ApprovalRequest(client: client, tool: tool, arguments: arguments, summary: summary)) else {
                record(.declined, "Declined in MacPeek")
                return .failure("The person declined “\(summary)” in MacPeek. Do not retry unless they ask.")
            }
            approved = true
        case .allow:
            break
        }
        do {
            let output = try await provider.call(name, arguments: arguments)
            record(output.isError ? .failed : (approved ? .approved : .done), output.text)
            return output
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            record(.failed, text)
            return .failure(text)
        }
    }

    static let instructions = """
    MacPeek is a menu-bar app on this Mac. Its tools read live system information (ports, processes, CPU, memory, GPU, \
    disk, network, containers, local AI models, sensors, history, alerts), change things the person allows (free a port, \
    quit a process, act on a container), change MacPeek's look, settings and Home widgets, and build and install peeks \
    (MacPeek plugins). Tools that change the Mac may ask the person in MacPeek first; if they decline, do not retry. \
    To build a peek: peek_scaffold, edit the code, run its build.sh, then peek_validate, peek_preview and peek_install.
    """
}
