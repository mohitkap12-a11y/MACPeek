import Foundation
import ControlKit
import PeekKit

// `macpeek`: MacPeek from the command line and for coding agents.
// Everything except `peek new|validate|preview|build` talks to the running MacPeek over its local control socket.

let version = "1.0.0"
let usage = """
macpeek \(version): MacPeek from the command line and for coding agents.

Usage:
  macpeek mcp                          MCP server on stdio (add this to Claude Code, Codex, Cursor…)
  macpeek setup <claude|codex|cursor|json>  Print the line or config that connects an agent
  macpeek status                       This Mac at a glance
  macpeek ports [port]                 Listening ports and their processes
  macpeek free-port <port> [--force]   Free a port (MacPeek may ask you first)
  macpeek ps [query]                   Processes by CPU
  macpeek quit <pid> [--force]         Quit a process (MacPeek may ask you first)
  macpeek tools                        Every tool MacPeek offers agents
  macpeek call <tool> ['{"json":"args"}']  Call any tool
  macpeek theme <glass|bento|aurora|graphite> [accent]
  macpeek peek new <folder> --id <id> [--name <name>] [--summary <text>] [--icon <sf-symbol>]
  macpeek peek build <folder>          Run the peek's build.sh
  macpeek peek validate <folder>       Check peek.json and the executable
  macpeek peek preview <folder>        Render every widget at every size
  macpeek peek install <folder>        Build if needed, check, and install into MacPeek
  macpeek peek list                    Installed peeks
  macpeek peek hash <folder>           The SHA-256 MacPeek pins for this package (for gallery reviews)
  macpeek peek gallery [query]         Search the gallery of reviewed peeks
  macpeek peek get <id>                Install a gallery peek (checked against its pinned SHA-256)

Options: --json prints the raw result. --socket <path> uses another control socket.
"""

struct CLIError: Error { let message: String }

var arguments = Array(CommandLine.arguments.dropFirst())
func takeFlag(_ name: String) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
}
func takeOption(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
    return value
}
let jsonOutput = takeFlag("--json")
let socketPath = takeOption("--socket") ?? ProcessInfo.processInfo.environment["MACPEEK_SOCKET"] ?? ControlServer.defaultSocketPath

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

/// Connects to MacPeek, opening it (macOS) when it is not running.
func connect() -> SocketConnection {
    if let connection = try? SocketConnection.connect(path: socketPath) { return connection }
    #if os(macOS)
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", "-b", "app.macpeek.MacPeek"]
    try? open.run()
    open.waitUntilExit()
    for _ in 0..<40 {
        usleep(250_000)
        if let connection = try? SocketConnection.connect(path: socketPath) { return connection }
    }
    #endif
    fail("""
    MacPeek is not running, or agent access is off.
    Open MacPeek and turn on Settings → AI & MCP → Let agents use MacPeek. (Socket: \(socketPath))
    """, code: 69)
}

/// A minimal MCP client over the control socket.
final class Client {
    let connection: SocketConnection
    var nextID = 1

    init() {
        connection = connect()
        _ = try? request("initialize", ["protocolVersion": .string(MCPServer.supportedProtocolVersions[0]),
                                         "clientInfo": ["name": "macpeek CLI", "version": .string(version)], "capabilities": [:]])
    }

    func request(_ method: String, _ params: JSONValue) throws -> JSONValue {
        let id = nextID
        nextID += 1
        guard connection.write(line: try RPCMessage(id: .number(Double(id)), method: method, params: params).line()) else {
            throw CLIError(message: "MacPeek closed the connection.")
        }
        while let line = connection.readLine() {
            guard let message = try? RPCMessage.parse(line), message.id?.intValue == id else { continue }
            if let error = message.error { throw CLIError(message: error.message) }
            return message.result ?? .null
        }
        throw CLIError(message: "MacPeek closed the connection.")
    }

    /// Calls a tool and prints its text (or JSON). Exits non-zero on a tool error.
    @discardableResult
    func call(_ tool: String, _ arguments: JSONValue = [:], print printResult: Bool = true) throws -> JSONValue {
        let result = try request("tools/call", ["name": .string(tool), "arguments": arguments])
        let isError = result["isError"]?.boolValue ?? false
        if printResult {
            if jsonOutput {
                print((result["structuredContent"] ?? result).pretty)
            } else if let text = result["content"]?.arrayValue?.first?["text"]?.stringValue {
                print(text)
            }
        }
        if isError { exit(1) }
        return result["structuredContent"] ?? .null
    }
}

extension JSONValue {
    var pretty: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(decoding: encoder.encode(self), as: UTF8.self)) ?? "null"
    }
}

func pad(_ value: String, _ width: Int) -> String {
    value.count >= width ? String(value.prefix(width)) : value + String(repeating: " ", count: width - value.count)
}

func table(_ rows: [[String]], header: [String]) {
    let widths = header.indices.map { column in min(48, ([header] + rows).map { $0[column].count }.max() ?? 0) }
    print(zip(header, widths).map { pad($0, $1) }.joined(separator: "  "))
    for row in rows { print(zip(row, widths).map { pad($0, $1) }.joined(separator: "  ")) }
}

func folderArgument(_ index: Int) -> URL {
    guard arguments.count > index else { fail("Give the peek's folder.") }
    return URL(fileURLWithPath: (arguments[index] as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
}

/// The path this executable runs from, for agent setup lines.
func executablePath() -> String {
    let path = CommandLine.arguments[0]
    if path.hasPrefix("/") { return URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
    if path.contains("/") { return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(path).standardizedFileURL.path }
    return path
}

/// Pipes stdio to the control socket for an agent's MCP client, until either side closes.
func runMCPBridge() -> Never {
    let connection = connect()
    let done = DispatchSemaphore(value: 0)
    Thread {
        while let line = readLine(strippingNewline: true) {
            if !connection.write(line: line) { break }
        }
        connection.close()
        done.signal()
    }.start()
    Thread {
        let output = FileHandle.standardOutput
        while let line = connection.readLine() {
            output.write(Data((line + "\n").utf8))
        }
        done.signal()
    }.start()
    done.wait()
    exit(0)
}

func runBuild(_ folder: URL) throws {
    let script = folder.appendingPathComponent("build.sh")
    guard FileManager.default.isExecutableFile(atPath: script.path) else {
        throw CLIError(message: "\(folder.path) has no executable build.sh. Build the entry named in peek.json yourself.")
    }
    let process = Process()
    process.executableURL = script
    process.currentDirectoryURL = folder
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CLIError(message: "build.sh failed (status \(process.terminationStatus)).") }
}

func validate(_ folder: URL, quiet: Bool = false) throws -> Bool {
    let (manifest, issues) = try PeekStore(root: FileManager.default.temporaryDirectory).inspect(folder: folder)
    let errors = issues.filter { $0.severity == .error }
    if !quiet || !errors.isEmpty {
        for issue in issues { print("\(issue.severity == .error ? "✗" : "!") \(issue.field): \(issue.message)") }
    }
    if errors.isEmpty && !quiet {
        print("✓ \(manifest.name) \(manifest.version) (\(manifest.id)) is valid.")
        print("  Asks for: " + manifest.permissions.descriptions.joined(separator: "; "))
    }
    return errors.isEmpty
}

final class ResultBox<T>: @unchecked Sendable { var value: Result<T, Error>? }

/// Runs async work from this synchronous command line.
func waitFor<T>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
    let semaphore = DispatchSemaphore(value: 0)
    let box = ResultBox<T>()
    Task {
        do { box.value = .success(try await work()) } catch { box.value = .failure(error) }
        semaphore.signal()
    }
    semaphore.wait()
    return try box.value!.get()
}

func portRow(_ port: JSONValue) -> [String] {
    let number = String(port["port"]?.intValue ?? 0)
    let proto = port["protocol"]?.stringValue ?? ""
    let address = port["address"]?.stringValue ?? ""
    let process = port["process"]?.stringValue ?? ""
    let pid = String(port["pid"]?.intValue ?? 0)
    return [number, proto, address, process, pid]
}

func processRow(_ entry: JSONValue) -> [String] {
    let pid = String(entry["pid"]?.intValue ?? 0)
    let cpu = String(format: "%.1f", entry["cpuPercent"]?.doubleValue ?? 0)
    let memory = String(entry["memoryMB"]?.intValue ?? 0)
    let user = entry["user"]?.stringValue ?? ""
    let name = entry["name"]?.stringValue ?? ""
    return [pid, cpu, memory, user, name]
}

func runPeekCommand() throws {
    guard arguments.count >= 2 else { print(usage); exit(64) }
    switch arguments[1] {
    case "new":
        let folder = folderArgument(2)
        guard let id = takeOption("--id") else { fail("Give an id: --id com.you.mypeek") }
        let options = PeekScaffold.Options(id: id, name: takeOption("--name"), summary: takeOption("--summary"),
                                           icon: takeOption("--icon") ?? "puzzlepiece.extension")
        let files = try PeekScaffold.write(options, to: folder)
        print("Created \(options.name) in \(folder.path):")
        for file in files { print("  \(file)") }
        print("\nNext: edit Sources/\(options.targetName)/main.swift and peek.json (see AGENTS.md), then:\n  cd \(folder.path) && ./build.sh && macpeek peek install .")
    case "build":
        try runBuild(folderArgument(2))
    case "validate":
        if !(try validate(folderArgument(2))) { exit(1) }
    case "preview":
        let folder = folderArgument(2)
        guard try validate(folder, quiet: true) else { exit(1) }
        let results = try waitFor { try await PeekHost.preview(folder: folder, hostVersion: version) }
        if jsonOutput { print(try JSONValue.encode(results).pretty); return }
        var failed = false
        for result in results {
            print("── \(result.widget) · \(result.size.title) (\(result.size.label))")
            if let error = result.error { print("✗ \(error)"); failed = true }
            for card in result.cards { print(card.plainText.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n")) }
        }
        if failed { exit(1) }
    case "install":
        let folder = folderArgument(2)
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("build.sh").path) && !takeFlag("--no-build") {
            try runBuild(folder)
        }
        guard try validate(folder, quiet: true) else { exit(1) }
        try Client().call("peek_install", ["folder": .string(folder.path)])
    case "list":
        let data = try Client().call("peeks_list", print: jsonOutput)
        if !jsonOutput {
            let rows = (data["peeks"]?.arrayValue ?? []).map { peek -> [String] in
                let state = peek["needsReview"]?.boolValue == true ? "needs review" : (peek["enabled"]?.boolValue == true ? "on" : "off")
                return [peek["id"]?.stringValue ?? "", peek["name"]?.stringValue ?? "", peek["builtIn"]?.boolValue == true ? "built-in" : (peek["version"]?.stringValue ?? ""), state]
            }
            table(rows, header: ["ID", "NAME", "VERSION", "STATE"])
        }
    case "hash":
        // Works without MacPeek running: installs into a throwaway store and prints the fingerprint it recorded.
        let folder = folderArgument(2)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("macpeek-hash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let peek = try PeekStore(root: scratch).install(from: folder, source: .local)
        if jsonOutput {
            print(JSONValue.object(["id": .string(peek.id), "version": .string(peek.manifest.version), "sha256": .string(peek.record.sha256)]).pretty)
        } else {
            print(peek.record.sha256)
        }
    case "gallery":
        let query = arguments.count > 2 ? arguments[2...].joined(separator: " ") : nil
        try Client().call("gallery_search", query.map { ["query": .string($0)] } ?? [:])
    case "get":
        guard arguments.count > 2 else { fail("Give a gallery id: macpeek peek get com.example.brewpeek") }
        try Client().call("gallery_install", ["id": .string(arguments[2])])
    default:
        print(usage)
        exit(64)
    }
}

do {
    guard let command = arguments.first else { print(usage); exit(0) }
    switch command {
    case "mcp":
        runMCPBridge()
    case "setup":
        let path = executablePath()
        switch arguments.dropFirst().first ?? "claude" {
        case "claude": print("claude mcp add --scope user macpeek -- \"\(path)\" mcp")
        case "codex": print("codex mcp add macpeek -- \"\(path)\" mcp")
        case "cursor", "json":
            print(JSONValue.object(["mcpServers": ["macpeek": ["command": .string(path), "args": ["mcp"]]]]).pretty)
        default: fail("Choose claude, codex, cursor or json.")
        }
    case "status":
        let client = Client()
        try client.call("device_info")
        try client.call("memory_stats")
        try client.call("ports_list", ["limit": 5])
    case "ports":
        var args: [String: JSONValue] = ["limit": 200]
        if arguments.count > 1, let port = Int(arguments[1]) { args["port"] = .number(Double(port)) }
        let data = try Client().call("ports_list", .object(args), print: jsonOutput)
        if !jsonOutput {
            let rows = (data["ports"]?.arrayValue ?? []).map(portRow)
            if rows.isEmpty { print(args["port"] != nil ? "Nothing is listening on that port." : "No listening ports.") }
            else { table(rows, header: ["PORT", "PROTO", "ADDRESS", "PROCESS", "PID"]) }
        }
    case "free-port", "kill-port":
        guard arguments.count > 1, let port = Int(arguments[1]) else { fail("Usage: macpeek free-port <port> [--force]") }
        try Client().call("port_free", ["port": .number(Double(port)), "force": .bool(takeFlag("--force"))])
    case "ps":
        var args: [String: JSONValue] = ["limit": 30]
        if arguments.count > 1 { args["query"] = .string(arguments[1]) }
        let data = try Client().call("processes_list", .object(args), print: jsonOutput)
        if !jsonOutput {
            let rows = (data["processes"]?.arrayValue ?? []).map(processRow)
            table(rows, header: ["PID", "CPU%", "MEM MB", "USER", "NAME"])
        }
    case "quit", "kill":
        guard arguments.count > 1, let pid = Int(arguments[1]) else { fail("Usage: macpeek quit <pid> [--force]") }
        try Client().call("process_quit", ["pid": .number(Double(pid)), "force": .bool(takeFlag("--force"))])
    case "tools":
        let result = try Client().request("tools/list", [:])
        let tools = result["tools"]?.arrayValue ?? []
        if jsonOutput { print(result.pretty) }
        else { table(tools.map { [$0["name"]?.stringValue ?? "", $0["description"]?.stringValue ?? ""] }, header: ["TOOL", "WHAT IT DOES"]) }
    case "call":
        guard arguments.count > 1 else { fail("Usage: macpeek call <tool> ['{\"json\":\"args\"}']") }
        let args = arguments.count > 2 ? try JSONDecoder().decode(JSONValue.self, from: Data(arguments[2].utf8)) : [:]
        try Client().call(arguments[1], args)
    case "theme":
        guard arguments.count > 1 else { fail("Usage: macpeek theme <glass|bento|aurora|graphite> [accent]") }
        var args: [String: JSONValue] = ["theme": .string(arguments[1])]
        if arguments.count > 2 { args["accent"] = .string(arguments[2]) }
        try Client().call("look_set", .object(args))
    case "peek":
        try runPeekCommand()
    case "--version", "version":
        print(version)
    case "help", "--help", "-h":
        print(usage)
    default:
        print(usage)
        exit(64)
    }
} catch let error as CLIError {
    fail(error.message)
} catch {
    fail((error as? LocalizedError)?.errorDescription ?? "\(error)")
}
exit(0)
