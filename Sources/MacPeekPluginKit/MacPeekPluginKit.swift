// MacPeekPluginKit: everything a peek needs to talk to MacPeek, in one dependency-free file.
// Docs: https://macpeek.app/docs/plugins
//
//     let peek = Peek()
//     peek.widget("status") { size in
//         [.stat(title: "Outdated", value: "\(count)", tone: count > 0 ? .warn : .good)]
//     }
//     peek.tool("upgrade_all") { _ in
//         let result = try Shell.run("brew", ["upgrade"])
//         return .text(result.succeeded ? "Upgraded" : result.error)
//     }
//     peek.run()
//
// MacPeek starts the peek, sends one JSON-RPC request per line on stdin and reads one answer per line on stdout.
// Print diagnostics to stderr (`Peek.log`), never to stdout.

import Foundation

/// How a value is coloured; each MacPeek theme picks its own colours.
public enum Tone: String {
    case neutral, accent, good, warn, bad
}

/// Widget footprint on MacPeek's 4-column Home grid: s 1×1, m 2×1, l 2×2, w 4×1, xl 4×2.
public enum Size: String {
    case s, m, l, w, xl
}

/// One block of UI. MacPeek draws it natively in every theme.
public struct Card {
    public let json: [String: Any]

    public static func stat(title: String, value: String, unit: String? = nil, detail: String? = nil, tone: Tone? = nil,
                            icon: String? = nil) -> Card {
        Card(json: compact(["type": "stat", "title": title, "value": value, "unit": unit, "detail": detail, "tone": tone?.rawValue, "icon": icon]))
    }

    /// `value` is 0...1.
    public static func gauge(title: String, value: Double, label: String? = nil, detail: String? = nil, tone: Tone? = nil) -> Card {
        Card(json: compact(["type": "gauge", "title": title, "value": value, "label": label, "detail": detail, "tone": tone?.rawValue]))
    }

    public static func list(title: String? = nil, items: [ListItem], emptyText: String? = nil) -> Card {
        Card(json: compact(["type": "list", "title": title, "items": items.map(\.json), "emptyText": emptyText]))
    }

    public static func table(title: String? = nil, columns: [String], rows: [[String]]) -> Card {
        Card(json: compact(["type": "table", "title": title, "columns": columns, "rows": rows]))
    }

    public enum ChartStyle: String { case line, area, bar }

    public static func chart(title: String? = nil, series: [(name: String, values: [Double])], unit: String? = nil,
                             style: ChartStyle = .line, maximum: Double? = nil) -> Card {
        Card(json: compact(["type": "chart", "title": title, "unit": unit, "style": style.rawValue, "maximum": maximum,
                            "series": series.map { ["name": $0.name, "values": $0.values] as [String: Any] }]))
    }

    public static func keyValue(title: String? = nil, _ pairs: [(String, String)]) -> Card {
        Card(json: compact(["type": "keyValue", "title": title, "pairs": pairs.map { ["key": $0.0, "value": $0.1] }]))
    }

    public enum TextStyle: String { case body, caption, mono, headline }

    public static func text(_ text: String, style: TextStyle = .body) -> Card {
        Card(json: ["type": "text", "text": text, "style": style.rawValue])
    }

    /// Buttons that run this peek's tools.
    public static func actions(_ buttons: [Button]) -> Card {
        Card(json: ["type": "actions", "buttons": buttons.map(\.json)])
    }

    public static func notice(_ text: String, tone: Tone = .neutral) -> Card {
        Card(json: ["type": "notice", "text": text, "tone": tone.rawValue])
    }
}

public struct ListItem {
    public let json: [String: Any]
    /// `action` names one of this peek's tools; MacPeek calls it with `arguments`, or `{"id": id}` without.
    /// `progress` (0...1) draws a thin bar under the row.
    public init(id: String, title: String, subtitle: String? = nil, trailing: String? = nil, icon: String? = nil, tone: Tone? = nil,
                action: String? = nil, actionTitle: String? = nil, arguments: [String: Any]? = nil, progress: Double? = nil) {
        json = compact(["id": id, "title": title, "subtitle": subtitle, "trailing": trailing, "icon": icon, "tone": tone?.rawValue,
                        "action": action, "actionTitle": actionTitle, "arguments": arguments, "progress": progress])
    }
}

public struct Button {
    public let json: [String: Any]
    /// `tool` names one of this peek's tools.
    public init(tool: String, title: String, icon: String? = nil, arguments: [String: Any]? = nil) {
        json = compact(["id": tool, "title": title, "icon": icon, "arguments": arguments])
    }
}

/// What a tool returns: a sentence for the person (and the agent), optional cards and optional structured data.
public struct ToolReply {
    public let json: [String: Any]
    public static func text(_ text: String, cards: [Card] = [], data: Any? = nil) -> ToolReply {
        ToolReply(json: compact(["text": text, "cards": cards.isEmpty ? nil : cards.map(\.json), "data": data]))
    }
    public static func failure(_ text: String) -> ToolReply {
        ToolReply(json: ["text": text, "isError": true])
    }
}

/// Arguments sent to a tool.
public struct Arguments {
    public let values: [String: Any]
    public func string(_ key: String) -> String? { values[key] as? String ?? (values[key].map { "\($0)" }) }
    public func int(_ key: String) -> Int? { (values[key] as? NSNumber)?.intValue ?? (values[key] as? String).flatMap(Int.init) }
    public func double(_ key: String) -> Double? { (values[key] as? NSNumber)?.doubleValue ?? (values[key] as? String).flatMap(Double.init) }
    public func bool(_ key: String) -> Bool? { values[key] as? Bool }
}

/// Runs commands the peek declared in `permissions.commands`.
public enum Shell {
    public struct Result {
        public let status: Int32
        public let output: String
        public let error: String
        public var succeeded: Bool { status == 0 }
    }

    /// Runs `command` (an absolute path, or a name looked up on PATH) and waits up to `timeout` seconds.
    @discardableResult
    public static func run(_ command: String, _ arguments: [String] = [], timeout: TimeInterval = 20) throws -> Result {
        let process = Process()
        if command.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: command)
            process.arguments = arguments
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [command] + arguments
        }
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try process.run()
        var outputData = Data(), errorData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outputData = output.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errorData = errors.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        if group.wait(timeout: .now() + timeout) == .timedOut { process.terminate() }
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: String(decoding: outputData, as: UTF8.self),
                      error: String(decoding: errorData, as: UTF8.self))
    }
}

/// The peek itself: register widgets and tools, then call `run()`.
public final class Peek {
    public typealias WidgetHandler = (_ size: Size) throws -> [Card]
    public typealias ToolHandler = (_ arguments: Arguments) throws -> ToolReply

    private var widgets: [String: WidgetHandler] = [:]
    private var tools: [String: ToolHandler] = [:]
    /// The folder MacPeek gives this peek for its own files.
    public let dataDirectory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACPEEK_DATA_DIR"] ?? FileManager.default.currentDirectoryPath)

    public init() {}

    /// Draws the widget with this id from `peek.json`.
    public func widget(_ id: String, _ handler: @escaping WidgetHandler) { widgets[id] = handler }

    /// Handles the tool with this name from `peek.json`.
    public func tool(_ name: String, _ handler: @escaping ToolHandler) { tools[name] = handler }

    public static func log(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    /// Answers MacPeek until it says `shutdown` or closes stdin.
    public func run() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty else { continue }
            guard let data = line.data(using: .utf8),
                  let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let method = message["method"] as? String else {
                reply(id: nil, error: (-32700, "Parse error"))
                continue
            }
            let id = message["id"]
            let params = message["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                reply(id: id, result: ["protocolVersion": 1])
            case "render":
                let widget = params["widget"] as? String ?? ""
                let size = Size(rawValue: params["size"] as? String ?? "m") ?? .m
                guard let handler = widgets[widget] else {
                    reply(id: id, error: (-32602, "Unknown widget \(widget)"))
                    continue
                }
                do { reply(id: id, result: ["cards": try handler(size).map(\.json)]) }
                catch { reply(id: id, result: ["cards": [Card.notice("\(error)", tone: .bad).json]]) }
            case "tool":
                let name = params["name"] as? String ?? ""
                guard let handler = tools[name] else {
                    reply(id: id, error: (-32601, "Unknown tool \(name)"))
                    continue
                }
                do { reply(id: id, result: try handler(Arguments(values: params["arguments"] as? [String: Any] ?? [:])).json) }
                catch { reply(id: id, result: ToolReply.failure("\(error)").json) }
            case "shutdown":
                reply(id: id, result: [:])
                exit(0)
            default:
                if id != nil { reply(id: id, error: (-32601, "Unknown method \(method)")) }
            }
        }
        exit(0)
    }

    private func reply(id: Any?, result: [String: Any]? = nil, error: (Int, String)? = nil) {
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id ?? NSNull()]
        if let error { message["error"] = ["code": error.0, "message": error.1] } else { message["result"] = result ?? [:] }
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: []) else { return }
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }
}

private func compact(_ dictionary: [String: Any?]) -> [String: Any] {
    dictionary.compactMapValues { $0 }
}
