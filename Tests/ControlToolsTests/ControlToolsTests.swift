import XCTest
import MacPeekCore
import CPUPeekKit
import PortPeekKit
import ProcessPeekKit
import PeekKit
import HomeKit
import LookKit
import ControlKit
import RemoteAgent
@testable import ControlTools

private struct Unreadable: Error {}

private final class Recorder: @unchecked Sendable {
    let lock = NSLock()
    var freed: [(Int, Bool)] = []
    var quit: [Int] = []
}

private let ports = [PortInfo(port: 3000, protocolType: .tcp, address: "*", processName: "node", pid: 4242),
                     PortInfo(port: 5432, protocolType: .tcp, address: "127.0.0.1", processName: "postgres", pid: 77)]
private let processes = ProcessSnapshot(entries: [
    ProcessEntry(pid: 4242, ppid: 1, uid: 501, user: "me", state: "S", startTime: nil, elapsed: "01:00", cpuPercent: 12.5,
                 residentKB: 204_800, executable: "/usr/local/bin/node"),
    ProcessEntry(pid: 77, ppid: 1, uid: 501, user: "me", state: "S", startTime: nil, elapsed: "10:00", cpuPercent: 0.4,
                 residentKB: 51_200, executable: "/opt/homebrew/bin/postgres"),
])

private func readers() -> AgentReaders {
    AgentReaders(device: { DeviceInfo(computerName: "Studio", localHostName: "studio", modelIdentifier: "Mac14,13", macOSVersion: "15.1", bootTime: nil) },
                 cpuTopology: { CPUTopology(chip: "M2", logicalCores: 8, groups: []) },
                 cpuSnapshot: { throw Unreadable() }, memory: { throw Unreadable() }, processUsage: { throw Unreadable() },
                 volumes: { throw Unreadable() }, networkCounters: { throw Unreadable() }, networkSnapshot: { throw Unreadable() },
                 ports: { ports }, processes: { processes }, sleep: { throw Unreadable() })
}

private func actions(_ recorder: Recorder) -> AgentActions {
    AgentActions(freePort: { port, force in
        recorder.lock.lock(); recorder.freed.append((port.port, force)); recorder.lock.unlock()
        return .terminated
    }, quitProcess: { entry, _ in
        recorder.lock.lock(); recorder.quit.append(entry.pid); recorder.lock.unlock()
        return .stillRunning
    })
}

private final class DictionaryBackend: SettingsBackend, @unchecked Sendable {
    var lookValue = LookSettings()
    var values: [GeneralSetting: JSONValue] = [.refreshInterval: 2, .confirmBeforeKill: true]
    func look() -> LookSettings { lookValue }
    func setLook(_ look: LookSettings) throws { lookValue = look }
    func value(_ setting: GeneralSetting) -> JSONValue { values[setting] ?? false }
    func set(_ setting: GeneralSetting, to value: JSONValue) throws { values[setting] = value }
}

final class BuiltinToolTests: XCTestCase {
    func testEveryBuiltinToolIsImplemented() async throws {
        let provider = BuiltinToolProvider(readers: readers(), actions: actions(Recorder()))
        for tool in await provider.tools() {
            do {
                _ = try await provider.call(tool.name, arguments: ["port": 1, "pid": 1, "container": "x", "action": "stop", "server": "1.1.1.1", "name": "a"])
            } catch let error as ToolError {
                XCTAssertFalse(error.message.hasPrefix("Unknown tool"), tool.name)
            } catch {
                // Fakes throw for unreadable data; that is fine here.
            }
        }
        let names = await provider.tools().map(\.name)
        XCTAssertEqual(names.count, BuiltinPeeks.tools.count)
        let disabled = BuiltinToolProvider(readers: readers(), actions: actions(Recorder()), disabledPeeks: { ["portpeek"] })
        let remaining = await disabled.tools().map(\.name)
        XCTAssertFalse(remaining.contains("ports_list"))
    }

    func testPortsAndFreePort() async throws {
        let recorder = Recorder()
        let provider = BuiltinToolProvider(readers: readers(), actions: actions(recorder))
        let list = try await provider.call("ports_list", arguments: [:])
        XCTAssertEqual(list.text, "2 listening sockets.")
        XCTAssertEqual(list.data?["ports"]?.arrayValue?.first?["process"], "node")
        let one = try await provider.call("ports_list", arguments: ["port": 5432])
        XCTAssertEqual(one.data?["total"], 1)

        let freed = try await provider.call("port_free", arguments: ["port": 3000])
        XCTAssertFalse(freed.isError)
        XCTAssertTrue(freed.text.contains("node"), freed.text)
        XCTAssertEqual(recorder.freed.map(\.0), [3000])
        let free = try await provider.call("port_free", arguments: ["port": 9999])
        XCTAssertTrue(free.text.contains("already free"))
        let summary = await provider.summary(for: "port_free", arguments: ["port": 3000])
        XCTAssertEqual(summary, "Free port 3000 (node, PID 4242)")
        do { _ = try await provider.call("port_free", arguments: [:]); XCTFail() } catch let error as ToolError { XCTAssertEqual(error, .missing("port")) }
    }

    func testProcesses() async throws {
        let recorder = Recorder()
        let provider = BuiltinToolProvider(readers: readers(), actions: actions(recorder))
        let byMemory = try await provider.call("processes_list", arguments: ["sort": "memory", "query": "post"])
        XCTAssertEqual(byMemory.data?["processes"]?.arrayValue?.map { $0["name"]?.stringValue }, ["postgres"])
        let quit = try await provider.call("process_quit", arguments: ["pid": 4242])
        XCTAssertTrue(quit.isError, "stillRunning is reported as not done")
        XCTAssertTrue(quit.text.contains("force"), quit.text)
        XCTAssertEqual(recorder.quit, [4242])
        let missing = try await provider.call("process_quit", arguments: ["pid": 1])
        XCTAssertTrue(missing.isError)
    }
}

final class SettingsAndHomeToolTests: XCTestCase {
    func testLookAndSettings() async throws {
        let backend = DictionaryBackend()
        let provider = SettingsToolProvider(backend: backend)
        let changed = try await provider.call("look_set", arguments: ["theme": "aurora", "accent": "lagoon", "menuBarLook": "glow"])
        XCTAssertEqual(backend.lookValue.theme, .aurora)
        XCTAssertEqual(backend.lookValue.accent.id, "lagoon")
        XCTAssertEqual(changed.data?["look"]?["menuBarLook"], "glow")
        do { _ = try await provider.call("look_set", arguments: ["accent": "peach"]); XCTFail() } catch is ToolError {}
        do { _ = try await provider.call("look_set", arguments: ["theme": "neon"]); XCTFail() } catch is ToolError {}
        _ = try await provider.call("settings_set", arguments: ["key": "refreshInterval", "value": 5])
        XCTAssertEqual(backend.values[.refreshInterval], 5)
        do { _ = try await provider.call("settings_set", arguments: ["key": "refreshInterval", "value": 50]); XCTFail() } catch is ToolError {}
        let themes = try await provider.call("themes_list", arguments: [:])
        XCTAssertEqual(themes.data?["themes"]?.arrayValue?.count, 4)
    }

    func testHomeTools() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString).json")
        let changes = Recorder()
        let provider = HomeToolProvider(store: HomeStore(url: url), catalog: { BuiltinPeeks.all }, onChange: { _ in
            changes.lock.lock(); changes.quit.append(0); changes.lock.unlock()
        })
        let home = try await provider.call("home_get", arguments: [:])
        XCTAssertEqual(home.data?["items"]?.arrayValue?.count, 8)
        let added = try await provider.call("home_add", arguments: ["peek": "processpeek", "widget": "top", "size": "xl"])
        XCTAssertTrue(added.text.hasPrefix("Added Processes"), added.text)
        do { _ = try await provider.call("home_add", arguments: ["peek": "processpeek", "widget": "top", "size": "s"]); XCTFail() } catch is ToolError {}
        do { _ = try await provider.call("home_add", arguments: ["peek": "nope", "widget": "x"]); XCTFail() } catch is ToolError {}
        _ = try await provider.call("home_move", arguments: ["id": "default-ports", "column": 0, "row": 0])
        XCTAssertEqual(HomeStore(url: url).load().readingOrder.first?.id, "default-ports")
        _ = try await provider.call("home_resize", arguments: ["id": "default-ports", "size": "xl"])
        _ = try await provider.call("home_remove", arguments: ["id": "default-gpu"])
        XCTAssertNil(HomeStore(url: url).load().item("default-gpu"))
        _ = try await provider.call("home_reset", arguments: [:])
        XCTAssertEqual(HomeStore(url: url).load(), .standard)
        XCTAssertEqual(changes.quit.count, 5, "every change but home_get")
    }
}

/// The built `macpeek-example-peek` and `macpeek` executables.
func builtProduct(_ name: String) -> URL {
    var directory = Bundle(for: PeekToolTests.self).bundleURL
    for _ in 0..<3 {
        let candidate = directory.appendingPathComponent(name)
        if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        directory.deleteLastPathComponent()
    }
    return directory.appendingPathComponent(name)
}

final class PeekToolTests: XCTestCase {
    func testScaffoldInstallReviewAndCallAPeekTool() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("peektools-\(UUID().uuidString)")
        let store = PeekStore(root: base.appendingPathComponent("store"))
        let host = PeekHost(store: store, dataRoot: base.appendingPathComponent("data"), hostVersion: "1", sandbox: false)
        let installed = Recorder()
        let provider = PeekToolProvider(store: store, host: host, hostVersion: "1", disabledBuiltins: { [] }, setBuiltin: { _, _ in },
                                        onInstalled: { _ in installed.lock.lock(); installed.quit.append(1); installed.lock.unlock() })
        let folder = base.appendingPathComponent("counter")
        let scaffold = try await provider.call("peek_scaffold", arguments: ["folder": .string(folder.path), "id": "com.example.counter", "name": "Counter"])
        XCTAssertTrue(scaffold.text.contains("AGENTS.md"))

        // Not built: validate reports the missing entry.
        let invalid = try await provider.call("peek_validate", arguments: ["folder": .string(folder.path)])
        XCTAssertTrue(invalid.isError)

        // "Build" by dropping in the example peek and matching its widgets and tools.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: builtProduct("macpeek-example-peek"), to: folder.appendingPathComponent("bin/Counter"))
        var manifest = try PeekManifest.decode(Data(contentsOf: folder.appendingPathComponent("peek.json")))
        manifest.widgets = [.init(id: "counter", title: "Counter", sizes: [.s, .m])]
        manifest.tools = [.init(name: "echo", description: "Echo.", inputSchema: ["type": "object", "properties": ["message": ["type": "string"]]]),
                          .init(name: "reset", description: "Reset.", destructive: true)]
        manifest.permissions.actions = ["reset"]
        try manifest.encoded().write(to: folder.appendingPathComponent("peek.json"))

        let valid = try await provider.call("peek_validate", arguments: ["folder": .string(folder.path)])
        XCTAssertFalse(valid.isError, valid.text)
        let preview = try await provider.call("peek_preview", arguments: ["folder": .string(folder.path)])
        XCTAssertFalse(preview.isError, preview.text)
        XCTAssertTrue(preview.text.contains("counter [s]: Renders: 1"), preview.text)

        let install = try await provider.call("peek_install", arguments: ["folder": .string(folder.path)])
        XCTAssertEqual(install.data?["needsReview"], true)
        XCTAssertEqual(installed.quit, [1])
        var names = await provider.tools().map(\.name)
        XCTAssertFalse(names.contains("counter__echo"), "not offered before review")
        do { _ = try await provider.call("peek_enable", arguments: ["id": "com.example.counter"]); XCTFail() } catch is ToolError {}

        try store.approve("com.example.counter")
        names = await provider.tools().map(\.name)
        XCTAssertTrue(names.contains("counter__echo"))
        let echoed = try await provider.call("counter__echo", arguments: ["message": "hello"])
        XCTAssertEqual(echoed.text, "Echo: hello")

        let list = try await provider.call("peeks_list", arguments: [:])
        XCTAssertEqual(list.data?["peeks"]?.arrayValue?.last?["id"], "com.example.counter")
        _ = try await provider.call("peek_uninstall", arguments: ["id": "com.example.counter"])
        XCTAssertEqual(store.installed(), [])
        await host.stopAll()
    }

    func testToolNames() {
        XCTAssertEqual(PeekToolProvider.toolName(peek: "com.you.brew-outdated", tool: "upgrade"), "brew_outdated__upgrade")
    }
}

final class CLITests: XCTestCase {
    private func run(_ arguments: [String], socket: String) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = builtProduct("macpeek-cli")
        process.arguments = arguments + ["--socket", socket]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func testCLIAgainstALiveControlSocket() throws {
        let path = "/tmp/mpcli-\(UUID().uuidString.prefix(8))/c.sock"
        let recorder = Recorder()
        let server = ControlServer(path: path) {
            MCPServer(provider: BuiltinToolProvider(readers: readers(), actions: actions(recorder)), version: "1",
                      policy: { ControlPolicy() }, approver: { _ in true }, log: ControlKit.ActivityLog())
        }
        try server.start()
        defer { server.stop() }

        var (status, output) = try run(["ports"], socket: path)
        XCTAssertEqual(status, 0, output)
        XCTAssertTrue(output.contains("PORT") && output.contains("postgres"), output)
        (status, output) = try run(["free-port", "3000"], socket: path)
        XCTAssertEqual(status, 0, output)
        XCTAssertEqual(recorder.freed.map(\.0), [3000])
        (status, output) = try run(["ps", "node", "--json"], socket: path)
        XCTAssertTrue(output.contains("\"pid\" : 4242"), output)
        (status, output) = try run(["call", "nope"], socket: path)
        XCTAssertEqual(status, 1)

        // `macpeek mcp` relays an MCP session over stdio.
        let process = Process()
        process.executableURL = builtProduct("macpeek-cli")
        process.arguments = ["mcp", "--socket", path]
        let input = Pipe(), result = Pipe()
        process.standardInput = input
        process.standardOutput = result
        try process.run()
        input.fileHandleForWriting.write(Data((#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"t"}}}"# + "\n" +
                                               #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"# + "\n").utf8))
        Thread.sleep(forTimeInterval: 0.5)
        try input.fileHandleForWriting.close()
        let text = String(decoding: result.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertTrue(text.contains("\"serverInfo\""), text)
        XCTAssertTrue(text.contains("port_free"), text)
    }

    func testCLIExplainsWhenMacPeekIsNotRunning() throws {
        let (status, output) = try run(["ports"], socket: "/tmp/no-such-\(UUID().uuidString.prefix(6)).sock")
        XCTAssertEqual(status, 69)
        XCTAssertTrue(output.contains("AI & MCP"), output)
    }

    func testPeekNewValidateOffline() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cli-new-\(UUID().uuidString)")
        var (status, output) = try run(["peek", "new", folder.path, "--id", "com.you.hello"], socket: "/tmp/x.sock")
        XCTAssertEqual(status, 0, output)
        (status, output) = try run(["peek", "validate", folder.path], socket: "/tmp/x.sock")
        XCTAssertEqual(status, 1)
        XCTAssertTrue(output.contains("entry"), output)
        (status, output) = try run(["setup", "cursor"], socket: "/tmp/x.sock")
        XCTAssertTrue(output.contains("\"mcpServers\""), output)
    }
}
