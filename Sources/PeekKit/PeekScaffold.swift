import Foundation

/// Writes a new peek: a Swift package with the plugin kit, a starter widget and tool, `peek.json`, and instructions a
/// coding agent follows (`AGENTS.md`). `macpeek peek new` and the `peek_scaffold` MCP tool use it.
public enum PeekScaffold {
    public struct Options: Equatable, Sendable {
        public var id: String
        public var name: String
        public var summary: String
        public var author: String?
        public var icon: String

        public init(id: String, name: String? = nil, summary: String? = nil, author: String? = nil, icon: String = "puzzlepiece.extension") {
            self.id = id
            self.name = name ?? PeekScaffold.displayName(for: id)
            self.summary = summary ?? "Describe in one sentence what this peek shows."
            self.author = author
            self.icon = icon
        }

        /// The Swift target and executable name: letters and digits of the name, e.g. `BrewPeek`.
        public var targetName: String {
            let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            let joined = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            let cleaned = joined.isEmpty ? "MyPeek" : joined
            return cleaned.first!.isNumber ? "Peek" + cleaned : cleaned
        }
    }

    /// `com.you.brew-outdated` → `Brew Outdated`.
    public static func displayName(for id: String) -> String {
        let last = id.split(separator: ".").last.map(String.init) ?? id
        return last.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    public enum ScaffoldError: Error, LocalizedError, Equatable {
        case invalidID(String)
        case folderNotEmpty(String)
        public var errorDescription: String? {
            switch self {
            case .invalidID(let id): return "\(id) is not a valid peek id. Use lowercase letters, digits, dots and hyphens, e.g. com.you.brewpeek."
            case .folderNotEmpty(let path): return "\(path) already exists and is not empty."
            }
        }
    }

    /// The manifest a new peek starts with.
    public static func manifest(_ options: Options) -> PeekManifest {
        PeekManifest(id: options.id, name: options.name, version: "0.1.0", author: options.author, summary: options.summary,
                     icon: options.icon, category: .other, entry: "bin/\(options.targetName)",
                     permissions: PeekPermissions(),
                     widgets: [.init(id: "status", title: options.name, sizes: [.s, .m, .l], refresh: 10)],
                     tools: [.init(name: "status", description: "Returns what the \(options.name) widget shows, as text.",
                                   inputSchema: ["type": "object", "properties": [:]])])
    }

    /// Relative path → contents.
    public static func files(_ options: Options) throws -> [String: String] {
        guard PeekValidator.isValidID(options.id) else { throw ScaffoldError.invalidID(options.id) }
        let target = options.targetName
        let manifestText = String(decoding: try manifest(options).encoded(), as: UTF8.self) + "\n"
        return [
            "peek.json": manifestText,
            "Package.swift": packageSwift(target: target),
            "Sources/\(target)/main.swift": mainSwift(options),
            "Sources/\(target)/MacPeekPluginKit.swift": pluginKitSource,
            "build.sh": buildScript(target: target),
            "AGENTS.md": agentGuide(options),
            "CLAUDE.md": "Read AGENTS.md: it explains how to build, check and install this MacPeek peek.\n",
            "README.md": "# \(options.name)\n\n\(options.summary)\n\nA [MacPeek](https://macpeek.app) peek. Build and install:\n\n```bash\n./build.sh\nmacpeek peek install .\n```\n",
            ".gitignore": ".build/\nbin/\n.swiftpm/\n",
        ]
    }

    /// Writes the peek into `folder` (created if needed; must be empty).
    @discardableResult
    public static func write(_ options: Options, to folder: URL) throws -> [String] {
        let fileManager = FileManager.default
        if let contents = try? fileManager.contentsOfDirectory(atPath: folder.path), !contents.isEmpty {
            throw ScaffoldError.folderNotEmpty(folder.path)
        }
        let files = try files(options)
        for (relative, contents) in files {
            let url = folder.appendingPathComponent(relative)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("build.sh").path)
        return files.keys.sorted()
    }

    static func packageSwift(target: String) -> String {
        """
        // swift-tools-version:5.9
        import PackageDescription

        let package = Package(
            name: "\(target)",
            platforms: [.macOS(.v13)],
            targets: [
                .executableTarget(name: "\(target)", path: "Sources/\(target)"),
            ]
        )

        """
    }

    static func buildScript(target: String) -> String {
        """
        #!/bin/bash
        # Builds the peek and puts the executable where peek.json's "entry" points.
        set -euo pipefail
        cd "$(dirname "$0")"
        swift build -c release --product \(target)
        mkdir -p bin
        cp "$(swift build -c release --show-bin-path)/\(target)" bin/\(target)
        echo "Built bin/\(target)"

        """
    }

    static func mainSwift(_ options: Options) -> String {
        """
        import Foundation

        // \(options.name): \(options.summary)
        // Widgets and tools here must match peek.json. See AGENTS.md.

        let peek = Peek()

        func uptime() -> String {
            let seconds = Int(ProcessInfo.processInfo.systemUptime)
            return "\\(seconds / 86_400)d \\(seconds % 86_400 / 3600)h"
        }

        peek.widget("status") { size in
            switch size {
            case .s:
                return [.stat(title: "Uptime", value: uptime(), icon: "\(options.icon)")]
            default:
                return [
                    .stat(title: "Uptime", value: uptime(), detail: "Since the last restart", tone: .accent, icon: "\(options.icon)"),
                    .keyValue([("Host", ProcessInfo.processInfo.hostName), ("macOS", ProcessInfo.processInfo.operatingSystemVersionString)]),
                ]
            }
        }

        peek.tool("status") { _ in
            .text("Up \\(uptime())", data: ["uptimeSeconds": Int(ProcessInfo.processInfo.systemUptime)])
        }

        peek.run()

        """
    }

    static func agentGuide(_ options: Options) -> String {
        """
        # Building the \(options.name) peek for MacPeek

        This folder is a MacPeek **peek** (a plugin). MacPeek runs `bin/\(options.targetName)` as a separate process and talks to it over
        stdin/stdout (JSON-RPC, one message per line). The peek never draws UI: it returns **cards** that MacPeek renders natively.

        ## Files
        - `peek.json`: id, name, version, summary, icon (an SF Symbol), widgets, tools and permissions. MacPeek reads this first.
        - `Sources/\(options.targetName)/main.swift`: register a handler for every widget and tool in `peek.json`, then `peek.run()`.
        - `Sources/\(options.targetName)/MacPeekPluginKit.swift`: the kit. Do not edit.
        - `build.sh`: builds and copies the executable to `bin/`.

        ## Widgets
        Each widget lists the sizes it supports: `s` 1×1, `m` 2×1, `l` 2×2, `w` 4×1, `xl` 4×2. The handler gets the size and should
        return less for small sizes (one `.stat` or `.gauge` for `s`). Keep each render fast (under 1 s); it is called every `refresh`
        seconds only while the widget is on screen.

        Cards: `.stat`, `.gauge` (0…1), `.list` (items may name a tool to run), `.table`, `.chart` (line/area/bar), `.keyValue`,
        `.text`, `.actions` (buttons that run tools), `.notice`. Tones: `.neutral`, `.accent`, `.good`, `.warn`, `.bad`.

        ## Tools
        Tools are MCP tools: agents (and `macpeek` on the command line) can call them. Give each a clear `description` and a JSON Schema
        `inputSchema`. A tool that changes anything on the Mac must have `"destructive": true` and be listed in `permissions.actions`;
        MacPeek asks the person before every run.

        ## Permissions
        Declare everything in `peek.json` → `permissions`: `commands` (executables you run with `Shell.run`), `network` (hosts),
        `files` (folders you change; reading needs none). The person approves them on install. Without network hosts the peek runs with no network.
        Write only inside `peek.dataDirectory`.

        ## Build, check, install
        ```bash
        ./build.sh                       # swift build -c release, copies bin/\(options.targetName)
        macpeek peek validate .          # checks peek.json and the executable
        macpeek peek preview .           # runs every widget at every size and prints the cards
        macpeek peek install .           # MacPeek shows "New peek ready · Review permissions · Enable"
        ```
        With MacPeek's MCP server connected you can use the `peek_validate`, `peek_preview` and `peek_install` tools instead.

        ## Rules
        - Print logs to stderr (`Peek.log`), never stdout.
        - Never ask for passwords or use `sudo`.
        - Keep the id stable; bump `version` for every install of a change.

        """
    }
}
