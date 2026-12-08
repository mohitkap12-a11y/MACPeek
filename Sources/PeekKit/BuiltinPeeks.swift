import Foundation
import MacPeekCore

/// The peeks that ship inside MacPeek, described by the same manifest as third-party peeks: their Home widgets and the
/// MCP tools (and CLI commands) they offer. Their screens and data stay native Swift.
public enum BuiltinPeeks {
    /// MacPeek's own peek: vitals, alerts, history and settings that belong to no single utility.
    public static let systemID = "system"

    private static let object: JSONValue = ["type": "object", "properties": [:]]

    private static func schema(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "object", "properties": .object(properties)]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        return .object(schema)
    }

    private static let limit: JSONValue = ["type": "integer", "description": "Most rows to return (default 25).", "minimum": 1, "maximum": 500]
    private static let force: JSONValue = ["type": "boolean", "description": "Send SIGKILL instead of asking the process to quit. Only after a normal quit failed."]

    private static func manifest(_ info: UtilityInfo, widgets: [PeekManifest.Widget], tools: [PeekManifest.Tool]) -> PeekManifest {
        PeekManifest(id: info.id, name: info.name, version: "1.0.0", author: "MacPeek", summary: info.tagline, icon: info.icon,
                     category: info.category == .developer ? .developer : .system, entry: nil,
                     permissions: PeekPermissions(actions: tools.filter(\.destructive).map(\.name)),
                     widgets: widgets, tools: tools, homepage: "https://macpeek.app")
    }

    public static let system = PeekManifest(
        id: systemID, name: "MacPeek", version: "1.0.0", author: "MacPeek",
        summary: "Vitals, sensors, alerts and history across your Mac.", icon: "gauge.with.dots.needle.67percent", category: .system,
        entry: nil,
        widgets: [
            .init(id: "vitals", title: "Vitals", sizes: [.w, .xl], refresh: 3),
            .init(id: "sensors", title: "Temperatures & fans", sizes: [.s, .m, .l], refresh: 5),
            .init(id: "power", title: "Battery & power", sizes: [.s, .m], refresh: 30),
            .init(id: "alerts", title: "Recent alerts", sizes: [.m, .l], refresh: 10),
            .init(id: "history", title: "24-hour history", sizes: [.w, .xl], refresh: 60),
            .init(id: "uptime", title: "Uptime", sizes: [.s], refresh: 60),
        ],
        tools: [
            .init(name: "device_info", description: "This Mac's model, chip, memory size, macOS version and uptime.", inputSchema: object),
            .init(name: "sensors_read", description: "Temperatures, fan speeds and power draw (battery or adapter) as macOS reports them.", inputSchema: object),
            .init(name: "history_read", description: "CPU, memory, GPU and network samples from MacPeek's 24-hour history.",
                  inputSchema: schema(["hours": ["type": "number", "description": "How far back, 1–24 (default 1)."],
                                       "points": ["type": "integer", "description": "Most samples to return (default 120)."]])),
            .init(name: "alerts_list", description: "Alerts MacPeek raised recently (high CPU, memory pressure, full disk, hot Mac…).", inputSchema: object),
        ],
        homepage: "https://macpeek.app")

    public static let cpu = manifest(UtilityCatalog.cpuPeek, widgets: [
        .init(id: "usage", title: "CPU", sizes: [.s, .m, .l, .w], refresh: 2),
        .init(id: "top", title: "Top CPU processes", sizes: [.l, .xl], refresh: 3),
    ], tools: [
        .init(name: "cpu_snapshot", description: "Overall and per-core CPU use, load average and thermal state, sampled now.", inputSchema: object),
    ])

    public static let memory = manifest(UtilityCatalog.memoryPeek, widgets: [
        .init(id: "pressure", title: "Memory", sizes: [.s, .m, .l], refresh: 3),
        .init(id: "top", title: "Top memory processes", sizes: [.l, .xl], refresh: 5),
    ], tools: [
        .init(name: "memory_stats", description: "Memory pressure, how memory is split (app, wired, compressed, cached, free) and swap use.", inputSchema: object),
    ])

    public static let disk = manifest(UtilityCatalog.diskPeek, widgets: [
        .init(id: "volumes", title: "Disk", sizes: [.s, .m, .l], refresh: 30),
    ], tools: [
        .init(name: "disk_volumes", description: "Mounted volumes with capacity, used and available space.", inputSchema: object),
    ])

    public static let gpu = manifest(UtilityCatalog.gpuPeek, widgets: [
        .init(id: "usage", title: "GPU", sizes: [.s, .m, .l], refresh: 3),
    ], tools: [
        .init(name: "gpu_snapshot", description: "GPU utilisation, memory and the apps using the GPU (and Neural Engine where reported).", inputSchema: object),
    ])

    public static let net = manifest(UtilityCatalog.netPeek, widgets: [
        .init(id: "throughput", title: "Network", sizes: [.m, .l, .w], refresh: 2),
        .init(id: "status", title: "Connection", sizes: [.s, .m], refresh: 15),
    ], tools: [
        .init(name: "network_status", description: "Active interface, IP addresses, router, DNS servers and Wi-Fi details.", inputSchema: object),
        .init(name: "network_throughput", description: "Bytes in and out per interface since boot (sample twice to get a rate).", inputSchema: object),
    ])

    public static let port = manifest(UtilityCatalog.portPeek, widgets: [
        .init(id: "listening", title: "Listening ports", sizes: [.m, .l, .xl], refresh: 5),
    ], tools: [
        .init(name: "ports_list", description: "Listening TCP and UDP ports with the process (name, PID, user) behind each.",
              inputSchema: schema(["port": ["type": "integer", "description": "Only this port number."], "limit": limit])),
        .init(name: "port_free", description: "Free a listening port by quitting the process that holds it. Re-checks the process first; SIGKILL only with force.",
              inputSchema: schema(["port": ["type": "integer", "description": "The port number, e.g. 3000."], "force": force], required: ["port"]),
              destructive: true),
    ])

    public static let process = manifest(UtilityCatalog.processPeek, widgets: [
        .init(id: "top", title: "Processes", sizes: [.l, .xl], refresh: 3),
    ], tools: [
        .init(name: "processes_list", description: "Running processes with CPU, memory, user and parent, heaviest first.",
              inputSchema: schema(["query": ["type": "string", "description": "Only processes whose name or command contains this."],
                                   "sort": ["type": "string", "enum": ["cpu", "memory", "name"], "description": "Default cpu."], "limit": limit])),
        .init(name: "process_quit", description: "Quit a process by PID. Re-checks it is the same process first; SIGKILL only with force.",
              inputSchema: schema(["pid": ["type": "integer"], "force": force], required: ["pid"]), destructive: true),
    ])

    public static let sleep = manifest(UtilityCatalog.sleepPeek, widgets: [
        .init(id: "status", title: "Sleep", sizes: [.s, .m], refresh: 30),
    ], tools: [
        .init(name: "sleep_status", description: "What is keeping the Mac awake (power assertions and their processes) and recent wakes.", inputSchema: object),
    ])

    public static let container = manifest(UtilityCatalog.containerPeek, widgets: [
        .init(id: "running", title: "Containers", sizes: [.m, .l, .xl], refresh: 5),
    ], tools: [
        .init(name: "containers_list", description: "Docker, Podman, OrbStack or Apple containers with status, image, ports and CPU/memory.", inputSchema: object),
        .init(name: "images_list", description: "Container images on this Mac with size and age.", inputSchema: object),
        .init(name: "container_action", description: "Start, stop, restart, pause, unpause or remove a container.",
              inputSchema: schema(["container": ["type": "string", "description": "Container id or name."],
                                   "action": ["type": "string", "enum": ["start", "stop", "restart", "pause", "unpause", "remove"]]],
                                  required: ["container", "action"]),
              destructive: true),
    ])

    public static let model = manifest(UtilityCatalog.modelPeek, widgets: [
        .init(id: "loaded", title: "Local AI models", sizes: [.m, .l], refresh: 5),
    ], tools: [
        .init(name: "models_running", description: "Local AI models loaded right now (Ollama, LM Studio, llama.cpp…) with memory use.", inputSchema: object),
        .init(name: "models_library", description: "Local AI models downloaded on this Mac with size.", inputSchema: object),
    ])

    public static let dns = manifest(UtilityCatalog.dnsPeek, widgets: [
        .init(id: "servers", title: "DNS", sizes: [.s, .m], refresh: 60),
    ], tools: [
        .init(name: "dns_config", description: "DNS servers and resolvers per domain, plus /etc/hosts overrides.", inputSchema: object),
        .init(name: "dns_lookup", description: "Ask one DNS server for a name and time the answer.",
              inputSchema: schema(["server": ["type": "string", "description": "Server IP, e.g. 1.1.1.1."],
                                   "name": ["type": "string", "description": "Name to resolve, e.g. github.com."]], required: ["server", "name"])),
    ])

    public static let usb = manifest(UtilityCatalog.usbPeek, widgets: [
        .init(id: "bluetooth", title: "Bluetooth batteries", sizes: [.m, .l], refresh: 60),
    ], tools: [
        .init(name: "bluetooth_devices", description: "Connected Bluetooth devices and battery levels macOS reports.", inputSchema: object),
    ])

    public static let display = manifest(UtilityCatalog.displayPeek, widgets: [], tools: [])
    public static let fileLock = manifest(UtilityCatalog.fileLockPeek, widgets: [], tools: [
        .init(name: "process_open_files", description: "Files, sockets and folders a process has open.",
              inputSchema: schema(["pid": ["type": "integer"]], required: ["pid"])),
    ])
    public static let env = manifest(UtilityCatalog.envPeek, widgets: [], tools: [])
    public static let sound = manifest(UtilityCatalog.soundPeek, widgets: [
        .init(id: "output", title: "Sound output", sizes: [.s, .m], refresh: 10),
    ], tools: [])
    public static let update = manifest(UtilityCatalog.updatePeek, widgets: [
        .init(id: "updates", title: "Updates", sizes: [.s, .m], refresh: 3600),
    ], tools: [])

    /// In Settings order.
    public static let all: [PeekManifest] = [system, cpu, memory, gpu, disk, net, port, process, container, model, sleep, dns, usb,
                                             display, sound, update, fileLock, env]

    public static func manifest(for id: String) -> PeekManifest? { all.first { $0.id == id } }

    /// Every built-in MCP tool.
    public static var tools: [(peek: PeekManifest, tool: PeekManifest.Tool)] {
        all.flatMap { peek in peek.tools.map { (peek, $0) } }
    }
}
