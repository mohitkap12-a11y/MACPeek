import Foundation
import MacPeekCore
import PeekKit
import ControlKit
import RemoteAgent
import PortPeekKit
import ProcessPeekKit
import ContainerPeekKit
import VitalsKit

/// The built-in peeks' MCP tools (see `BuiltinPeeks`), answered by the same readers and safe actions MacPeek Remote uses.
public struct BuiltinToolProvider: ToolProvider {
    let readers: AgentReaders
    let actions: AgentActions
    /// Peeks the person switched off: their tools are not offered.
    let disabledPeeks: @Sendable () -> Set<String>

    public init(readers: AgentReaders, actions: AgentActions, disabledPeeks: @escaping @Sendable () -> Set<String> = { [] }) {
        self.readers = readers
        self.actions = actions
        self.disabledPeeks = disabledPeeks
    }

    public func tools() async -> [ControlTool] {
        let disabled = disabledPeeks()
        return BuiltinPeeks.tools.filter { !disabled.contains($0.peek.id) }.map { peek, tool in
            ControlTool(name: tool.name, description: tool.description, inputSchema: tool.inputSchema ?? ["type": "object", "properties": [:]],
                        group: tool.destructive ? .act : .read, peek: peek.id)
        }
    }

    /// A one-line description of an action for the approval prompt: names the process, port or container.
    public func summary(for name: String, arguments: JSONValue) async -> String? {
        switch name {
        case "port_free":
            guard let number = arguments["port"]?.intValue else { return nil }
            let owners = ((try? await readers.ports()) ?? []).filter { $0.port == number }
            let who = owners.first.map { " (\($0.processName), PID \($0.pid))" } ?? ""
            return "\(arguments["force"]?.boolValue == true ? "Force-free" : "Free") port \(number)\(who)"
        case "process_quit":
            guard let pid = arguments["pid"]?.intValue else { return nil }
            let entry = try? await readers.processes().entry(pid: pid)
            return "\(arguments["force"]?.boolValue == true ? "Force quit" : "Quit") \(entry?.name ?? "process") (PID \(pid))"
        case "container_action":
            guard let action = arguments["action"]?.stringValue, let container = arguments["container"]?.stringValue else { return nil }
            return "\(ContainerAction(rawValue: action)?.title ?? action) container \(container)"
        default:
            return nil
        }
    }

    public func call(_ name: String, arguments: JSONValue) async throws -> ToolOutput {
        let limit = min(max(arguments["limit"]?.intValue ?? 25, 1), 500)
        switch name {
        case "device_info":
            let device = readers.device()
            return try output("\(device.displayName), macOS \(device.macOSVersion)", device)
        case "sensors_read":
            return try output("Sensors read.", try readers.sensors())
        case "history_read":
            let hours = min(max(arguments["hours"]?.doubleValue ?? 1, 0.05), 24)
            let points = min(max(arguments["points"]?.intValue ?? 120, 1), 2000)
            let history = try await readers.vitalsHistory(Date().addingTimeInterval(-hours * 3600), points)
            return try output("\(history.count) samples from the last \(Self.format(hours)) h.", ["points": try JSONValue.encode(history)])
        case "alerts_list":
            let alerts = try await readers.alerts()
            return try output(alerts.isEmpty ? "No recent alerts." : "\(alerts.count) recent alerts.", ["alerts": try JSONValue.encode(alerts)])
        case "cpu_snapshot":
            return try output("CPU sampled.", ["topology": try JSONValue.encode(readers.cpuTopology()), "snapshot": try JSONValue.encode(readers.cpuSnapshot())])
        case "memory_stats":
            let memory = try readers.memory()
            return try output("Memory pressure: \(memory.pressure.map { "\($0)" } ?? "unknown").", memory)
        case "disk_volumes":
            return try output("Volumes read.", ["volumes": try JSONValue.encode(readers.volumes())])
        case "gpu_snapshot":
            return try output("GPU sampled.", try await readers.gpu())
        case "network_status":
            return try output("Network read.", try await readers.networkSnapshot())
        case "network_throughput":
            return try output("Interface counters since boot. Call again and subtract for a rate.",
                              ["interfaces": try JSONValue.encode(readers.networkCounters()), "date": .string(ISO8601DateFormatter().string(from: Date()))])
        case "ports_list":
            var ports = try await readers.ports()
            if let port = arguments["port"]?.intValue { ports = ports.filter { $0.port == port } }
            ports.sort { ($0.port, $0.pid) < ($1.port, $1.pid) }
            let rows: [JSONValue] = ports.prefix(limit).map { port in
                ["port": .number(Double(port.port)), "protocol": .string(port.protocolType.rawValue), "address": .string(port.address),
                 "process": .string(port.processName), "pid": .number(Double(port.pid)), "user": port.user.map { .string($0) } ?? .null]
            }
            let text = ports.isEmpty ? (arguments["port"] != nil ? "Nothing is listening on port \(arguments["port"]!.intValue ?? 0)." : "No listening ports.")
                : "\(ports.count) listening \(ports.count == 1 ? "socket" : "sockets")" + (ports.count > limit ? " (showing \(limit))." : ".")
            return ToolOutput(text: text, data: ["ports": .array(rows), "total": .number(Double(ports.count))])
        case "port_free":
            guard let number = arguments["port"]?.intValue else { throw ToolError.missing("port") }
            let owners = try await readers.ports().filter { $0.port == number }
            guard !owners.isEmpty else { return ToolOutput(text: "Nothing is listening on port \(number); it is already free.") }
            let force = arguments["force"]?.boolValue ?? false
            var messages: [String] = []
            var failed = false
            for owner in Dictionary(grouping: owners, by: \.pid).values.compactMap(\.first) {
                let result = await actions.freePort(owner, force)
                failed = failed || !result.isSuccess
                messages.append(result.message(for: ProcessTarget(pid: owner.pid, processName: owner.processName, startTime: owner.startTime),
                                               resourceLabel: "port \(number)"))
            }
            if failed && !force { messages.append("If it must go, call port_free again with force: true.") }
            return ToolOutput(text: messages.joined(separator: " "), isError: failed)
        case "processes_list":
            let snapshot = try await readers.processes()
            var entries = snapshot.entries
            if let query = arguments["query"]?.stringValue?.lowercased(), !query.isEmpty {
                entries = entries.filter { $0.executable.lowercased().contains(query) }
            }
            switch arguments["sort"]?.stringValue {
            case "memory": entries.sort { $0.residentKB > $1.residentKB }
            case "name": entries.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            default: entries.sort { $0.cpuPercent > $1.cpuPercent }
            }
            let rows: [JSONValue] = entries.prefix(limit).map { entry in
                ["pid": .number(Double(entry.pid)), "name": .string(entry.name), "cpuPercent": .number(entry.cpuPercent),
                 "memoryMB": .number((Double(entry.residentKB) / 1024).rounded()), "user": .string(entry.user),
                 "parent": .number(Double(entry.ppid)), "command": .string(entry.executable)]
            }
            return ToolOutput(text: "\(entries.count) processes" + (entries.count > limit ? " (showing \(limit))." : "."),
                              data: ["processes": .array(rows), "total": .number(Double(entries.count))])
        case "process_quit":
            guard let pid = arguments["pid"]?.intValue else { throw ToolError.missing("pid") }
            guard let entry = try await readers.processes().entry(pid: pid) else { return .failure("No process with PID \(pid) is running.") }
            let force = arguments["force"]?.boolValue ?? false
            let result = await actions.quitProcess(entry, force)
            let text = result.message(for: ProcessTarget(pid: pid, processName: entry.name, startTime: entry.identityStartTime),
                                      resourceLabel: "\(entry.name)")
            return ToolOutput(text: text + (!result.isSuccess && !force ? " Call process_quit with force: true only if it must go." : ""),
                              isError: !result.isSuccess)
        case "process_open_files":
            guard let pid = arguments["pid"]?.intValue else { throw ToolError.missing("pid") }
            guard let entry = try await readers.processes().entry(pid: pid) else { return .failure("No process with PID \(pid) is running.") }
            return try output("Open files of \(entry.name).", try await readers.openFiles(entry))
        case "sleep_status":
            return try output("Sleep status read.", try await readers.sleep())
        case "containers_list":
            return try output("Containers read.", try await readers.containers())
        case "images_list":
            return try output("Images read.", try await readers.images())
        case "container_action":
            guard let reference = arguments["container"]?.stringValue else { throw ToolError.missing("container") }
            guard let action = arguments["action"]?.stringValue.flatMap(ContainerAction.init(rawValue:)) else {
                throw ToolError("action must be one of: \(ContainerAction.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            let snapshot = try await readers.containers()
            for engine in snapshot.engines {
                if let container = engine.containers.first(where: { $0.id == reference || $0.shortID == reference || $0.name == reference || $0.id.hasPrefix(reference) && reference.count >= 6 }) {
                    let result = await actions.containerAction(action, container, engine.kind)
                    return ToolOutput(text: result.message(action: action, name: container.name), isError: !result.isSuccess)
                }
            }
            return .failure("No container named or with id \(reference).")
        case "models_running":
            return try output("Loaded models read.", try await readers.models())
        case "models_library":
            return try output("Downloaded models read.", try await readers.modelLibrary())
        case "dns_config":
            return try output("DNS configuration read.", ["configuration": try JSONValue.encode(await readers.dnsConfiguration()),
                                                          "overrides": (try? JSONValue.encode(await readers.dnsOverrides())) ?? .null])
        case "dns_lookup":
            guard let server = arguments["server"]?.stringValue else { throw ToolError.missing("server") }
            guard let host = arguments["name"]?.stringValue else { throw ToolError.missing("name") }
            return try output("Asked \(server) for \(host).", try await readers.dnsProbe(server, host))
        case "bluetooth_devices":
            return try output("Bluetooth devices read.", try await readers.bluetooth())
        default:
            throw ToolError("Unknown tool \(name).")
        }
    }

    private func output<T: Encodable>(_ text: String, _ value: T) throws -> ToolOutput {
        ToolOutput(text: text, data: try JSONValue.encode(value))
    }

    private func output(_ text: String, _ value: JSONValue) throws -> ToolOutput {
        ToolOutput(text: text, data: value)
    }

    static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}
