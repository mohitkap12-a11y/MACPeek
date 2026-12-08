import XCTest
import PeekKit
@testable import ControlKit

private struct FakeProvider: ToolProvider {
    func tools() async -> [ControlTool] {
        [ControlTool(name: "ports_list", description: "List ports.", group: .read),
         ControlTool(name: "port_free", description: "Free a port.",
                     inputSchema: ["type": "object", "properties": ["port": ["type": "integer"]], "required": ["port"]], group: .act),
         ControlTool(name: "theme_set", description: "Set theme.", group: .settings)]
    }

    func call(_ name: String, arguments: JSONValue) async throws -> ToolOutput {
        switch name {
        case "ports_list": return ToolOutput(text: "1 port", data: ["ports": [["port": 3000]]])
        case "port_free":
            guard let port = arguments["port"]?.intValue else { throw ToolError.missing("port") }
            return ToolOutput(text: "Freed \(port)")
        default: return ToolOutput(text: "ok")
        }
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

final class MCPServerTests: XCTestCase {
    private func server(policy: ControlPolicy = ControlPolicy(), approve: Bool = true, asked: Box<[String]> = Box([]),
                        log: ActivityLog = ActivityLog()) -> MCPServer {
        MCPServer(provider: FakeProvider(), version: "1.0.0", policy: { policy }, approver: { request in
            asked.value.append(request.summary)
            return approve
        }, log: log)
    }

    private func request(_ server: MCPServer, _ method: String, _ params: JSONValue? = nil, id: JSONValue = 1) async throws -> JSONValue {
        let line = try RPCMessage(id: id, method: method, params: params).line()
        let handled = await server.handle(line: line)
        let answer = try XCTUnwrap(handled)
        let message = try RPCMessage.parse(answer)
        if let error = message.error { throw error }
        return message.result ?? .null
    }

    func testHandshakeAndList() async throws {
        let server = server()
        let result = try await request(server, "initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "claude-code", "version": "2"]])
        XCTAssertEqual(result["protocolVersion"], "2025-06-18")
        XCTAssertEqual(result["serverInfo"]?["name"], "macpeek")
        XCTAssertEqual(server.client, "claude-code")
        let unknownVersion = try await request(server, "initialize", ["protocolVersion": "1999-01-01"])
        XCTAssertEqual(unknownVersion["protocolVersion"]?.stringValue, MCPServer.supportedProtocolVersions[0])

        let notification = try RPCMessage(id: nil, method: "notifications/initialized").line()
        let silent = await server.handle(line: notification)
        XCTAssertNil(silent)

        let list = try await request(server, "tools/list")
        let tools = try XCTUnwrap(list["tools"]?.arrayValue)
        XCTAssertEqual(tools.map { $0["name"]?.stringValue }, ["ports_list", "port_free", "theme_set"])
        XCTAssertEqual(tools[0]["annotations"]?["readOnlyHint"], true)
        XCTAssertEqual(tools[1]["annotations"]?["destructiveHint"], true)

        do { _ = try await request(server, "nope/nope"); XCTFail() } catch let error as RPCError { XCTAssertEqual(error.code, RPCError.methodNotFound) }
        let garbage = await server.handle(line: "{not json")
        XCTAssertTrue(garbage?.contains("-32700") ?? false)
    }

    func testReadsRunWithoutAsking() async throws {
        let asked = Box<[String]>([]), log = ActivityLog()
        let server = server(asked: asked, log: log)
        let result = try await request(server, "tools/call", ["name": "ports_list", "arguments": [:]])
        XCTAssertEqual(result["isError"], false)
        XCTAssertEqual(result["structuredContent"]?["ports"]?.arrayValue?.count, 1)
        XCTAssertEqual(result["content"]?.arrayValue?.first?["text"], "1 port")
        XCTAssertEqual(asked.value, [])
        XCTAssertEqual(log.entries.first?.outcome, .done)
    }

    func testActionsAskAndRespectTheAnswer() async throws {
        let asked = Box<[String]>([]), log = ActivityLog()
        var result = try await request(server(asked: asked, log: log), "tools/call", ["name": "port_free", "arguments": ["port": 3000]])
        XCTAssertEqual(result["isError"], false)
        XCTAssertEqual(asked.value.count, 1)
        XCTAssertEqual(log.entries.first?.outcome, .approved)

        result = try await request(server(approve: false, log: log), "tools/call", ["name": "port_free", "arguments": ["port": 3000]])
        XCTAssertEqual(result["isError"], true)
        XCTAssertEqual(log.entries.first?.outcome, .declined)
        XCTAssertEqual(log.entries.count, 2)

        result = try await request(server(log: log), "tools/call", ["name": "port_free", "arguments": [:]])
        XCTAssertEqual(result["isError"], true)
        XCTAssertEqual(result["content"]?.arrayValue?.first?["text"], "Missing argument: port.")
        XCTAssertEqual(log.entries.first?.outcome, .failed)
    }

    func testDeniedGroupsAreHiddenAndRefused() async throws {
        var policy = ControlPolicy()
        policy.modes[.act] = .deny
        let server = server(policy: policy)
        let names = try await request(server, "tools/list")["tools"]?.arrayValue?.compactMap { $0["name"]?.stringValue }
        XCTAssertEqual(names, ["ports_list", "theme_set"])
        let result = try await request(server, "tools/call", ["name": "port_free", "arguments": ["port": 1]])
        XCTAssertEqual(result["isError"], true)

        let off = self.server(policy: ControlPolicy(enabled: false))
        let none = try await request(off, "tools/list")["tools"]?.arrayValue
        XCTAssertEqual(none, [])
    }

    func testPolicyCodingKeepsDefaultsForMissingGroups() throws {
        let policy = try JSONDecoder().decode(ControlPolicy.self, from: Data(#"{"modes":{"act":"allow"}}"#.utf8))
        XCTAssertEqual(policy.mode(for: .act), .allow)
        XCTAssertEqual(policy.mode(for: .peeks), .ask)
        XCTAssertEqual(try JSONDecoder().decode(ControlPolicy.self, from: JSONEncoder().encode(policy)), policy)
    }

    func testActivityLogPersistsAndCaps() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("activity-\(UUID().uuidString).json")
        let log = ActivityLog(url: url, capacity: 3)
        for index in 0..<5 {
            log.append(.init(date: Date(), client: "c", tool: "t\(index)", arguments: "{}", outcome: .done, message: ""))
        }
        XCTAssertEqual(log.entries.map(\.tool), ["t4", "t3", "t2"])
        XCTAssertEqual(ActivityLog(url: url).entries.map(\.tool), ["t4", "t3", "t2"])
    }
}

final class SocketTests: XCTestCase {
    func testMCPOverTheControlSocket() async throws {
        let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent("mp-\(UUID().uuidString.prefix(8))")
        let path = directory.appendingPathComponent("c.sock").path
        let server = ControlServer(path: path) {
            MCPServer(provider: FakeProvider(), version: "1", policy: { ControlPolicy() }, approver: { _ in true }, log: ActivityLog())
        }
        try server.start()
        defer { server.stop() }

        var attributes = try FileManager.default.attributesOfItem(atPath: path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let connection = try SocketConnection.connect(path: path)
        XCTAssertTrue(connection.write(line: try RPCMessage(id: 1, method: "initialize", params: ["clientInfo": ["name": "test"]]).line()))
        XCTAssertTrue(connection.write(line: try RPCMessage(id: 2, method: "tools/call", params: ["name": "port_free", "arguments": ["port": 8080]]).line()))
        var answers: [Int: RPCMessage] = [:]
        for _ in 0..<2 {
            let message = try RPCMessage.parse(try XCTUnwrap(connection.readLine()))
            answers[message.id?.intValue ?? 0] = message
        }
        XCTAssertEqual(answers[1]?.result?["serverInfo"]?["name"], "macpeek")
        XCTAssertEqual(answers[2]?.result?["content"]?.arrayValue?.first?["text"], "Freed 8080")
        connection.close()

        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        attributes = [:]
        XCTAssertThrowsError(try SocketConnection.connect(path: path))
    }
}
