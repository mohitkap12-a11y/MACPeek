import Foundation

/// `peek.json`: everything MacPeek needs to know about a peek before running it. Built-in peeks are described by the
/// same manifest (with `entry == nil`), so Home, Settings and MCP treat every peek alike.
public struct PeekManifest: Codable, Equatable, Sendable, Identifiable {
    /// The manifest format this build of MacPeek writes and reads.
    public static let currentSchema = 1

    public var schema: Int
    /// Reverse-DNS or simple lowercase id, e.g. `com.example.wifi-ssid` or `brewpeek`. Unique on a Mac.
    public var id: String
    public var name: String
    /// Semantic version, `1.2.3`.
    public var version: String
    public var author: String?
    /// One sentence shown in Settings and the gallery.
    public var summary: String
    /// SF Symbol name.
    public var icon: String
    public var category: Category
    /// Path of the executable, relative to the peek's folder. `nil` for built-in peeks.
    public var entry: String?
    /// Extra arguments passed to `entry`.
    public var arguments: [String]?
    public var permissions: PeekPermissions
    public var widgets: [Widget]
    public var tools: [Tool]
    /// Where the source lives, shown in Settings (a URL).
    public var homepage: String?
    /// Lowest MacPeek version this peek needs.
    public var minimumMacPeek: String?

    public enum Category: String, Codable, CaseIterable, Sendable {
        case system, developer, network, media, productivity, other

        public var title: String {
            switch self {
            case .system: return "System"
            case .developer: return "Developer"
            case .network: return "Network"
            case .media: return "Media"
            case .productivity: return "Productivity"
            case .other: return "Other"
            }
        }
    }

    /// A Home widget the peek can draw.
    public struct Widget: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var sizes: [WidgetSize]
        /// Seconds between renders while the widget is on screen. Clamped to 1...3600.
        public var refresh: Double?

        public init(id: String, title: String, sizes: [WidgetSize], refresh: Double? = nil) {
            self.id = id
            self.title = title
            self.sizes = sizes
            self.refresh = refresh
        }

        public var refreshInterval: TimeInterval { min(max(refresh ?? 5, 1), 3600) }
        public var defaultSize: WidgetSize { sizes.contains(.m) ? .m : (sizes.sorted().first ?? .m) }
    }

    /// An MCP tool (and CLI command) the peek offers.
    public struct Tool: Codable, Equatable, Sendable, Identifiable {
        public var name: String
        public var description: String
        /// JSON Schema of the arguments (an object schema). Omitted means no arguments.
        public var inputSchema: JSONValue?
        /// Changes something on the Mac. MacPeek asks before running it, every time, unless the person allows the group.
        public var destructive: Bool

        public var id: String { name }

        public init(name: String, description: String, inputSchema: JSONValue? = nil, destructive: Bool = false) {
            self.name = name
            self.description = description
            self.inputSchema = inputSchema
            self.destructive = destructive
        }

        private enum CodingKeys: String, CodingKey { case name, description, inputSchema, destructive }
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            description = try container.decode(String.self, forKey: .description)
            inputSchema = try container.decodeIfPresent(JSONValue.self, forKey: .inputSchema)
            destructive = try container.decodeIfPresent(Bool.self, forKey: .destructive) ?? false
        }
    }

    public init(schema: Int = PeekManifest.currentSchema, id: String, name: String, version: String, author: String? = nil,
                summary: String, icon: String, category: Category, entry: String?, arguments: [String]? = nil,
                permissions: PeekPermissions = PeekPermissions(), widgets: [Widget] = [], tools: [Tool] = [],
                homepage: String? = nil, minimumMacPeek: String? = nil) {
        self.schema = schema
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.summary = summary
        self.icon = icon
        self.category = category
        self.entry = entry
        self.arguments = arguments
        self.permissions = permissions
        self.widgets = widgets
        self.tools = tools
        self.homepage = homepage
        self.minimumMacPeek = minimumMacPeek
    }

    private enum CodingKeys: String, CodingKey {
        case schema, id, name, version, author, summary, icon, category, entry, arguments, permissions, widgets, tools, homepage, minimumMacPeek
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schema = try container.decodeIfPresent(Int.self, forKey: .schema) ?? Self.currentSchema
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        version = try container.decode(String.self, forKey: .version)
        author = try container.decodeIfPresent(String.self, forKey: .author)
        summary = try container.decode(String.self, forKey: .summary)
        icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? "puzzlepiece.extension"
        category = try container.decodeIfPresent(Category.self, forKey: .category) ?? .other
        entry = try container.decodeIfPresent(String.self, forKey: .entry)
        arguments = try container.decodeIfPresent([String].self, forKey: .arguments)
        permissions = try container.decodeIfPresent(PeekPermissions.self, forKey: .permissions) ?? PeekPermissions()
        widgets = try container.decodeIfPresent([Widget].self, forKey: .widgets) ?? []
        tools = try container.decodeIfPresent([Tool].self, forKey: .tools) ?? []
        homepage = try container.decodeIfPresent(String.self, forKey: .homepage)
        minimumMacPeek = try container.decodeIfPresent(String.self, forKey: .minimumMacPeek)
    }

    public var isBuiltIn: Bool { entry == nil }

    public static func decode(_ data: Data) throws -> PeekManifest {
        try JSONDecoder().decode(PeekManifest.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// What a peek says it needs. Shown before install and approved by the person; a later version that asks for more is
/// held until approved again.
public struct PeekPermissions: Codable, Equatable, Hashable, Sendable {
    /// Executables the peek runs, by absolute path (`/usr/bin/pmset`) or name looked up on PATH (`brew`).
    public var commands: [String]
    /// Hosts the peek connects to (`api.github.com`). Empty means no network.
    public var network: [String]
    /// Files or folders the peek changes, `~` allowed (`/opt/homebrew`). Reading needs no permission; writing anywhere
    /// else than its own data folder is blocked by the sandbox.
    public var files: [String]
    /// Ids of the peek's own destructive tools. Each asks before it runs.
    public var actions: [String]

    public init(commands: [String] = [], network: [String] = [], files: [String] = [], actions: [String] = []) {
        self.commands = commands
        self.network = network
        self.files = files
        self.actions = actions
    }

    private enum CodingKeys: String, CodingKey { case commands, network, files, actions }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        commands = try container.decodeIfPresent([String].self, forKey: .commands) ?? []
        network = try container.decodeIfPresent([String].self, forKey: .network) ?? []
        files = try container.decodeIfPresent([String].self, forKey: .files) ?? []
        actions = try container.decodeIfPresent([String].self, forKey: .actions) ?? []
    }

    public var isEmpty: Bool { commands.isEmpty && network.isEmpty && files.isEmpty && actions.isEmpty }

    /// What `newer` asks for that `self` (the approved set) does not.
    public func added(in newer: PeekPermissions) -> PeekPermissions {
        PeekPermissions(commands: newer.commands.filter { !commands.contains($0) },
                        network: newer.network.filter { !network.contains($0) },
                        files: newer.files.filter { !files.contains($0) },
                        actions: newer.actions.filter { !actions.contains($0) })
    }

    /// Whether `self` (approved) covers everything `requested` asks for.
    public func covers(_ requested: PeekPermissions) -> Bool { added(in: requested).isEmpty }

    /// Plain-language lines for the approval sheet.
    public var descriptions: [String] {
        var lines: [String] = []
        if !commands.isEmpty { lines.append("Runs " + commands.joined(separator: ", ")) }
        if !network.isEmpty { lines.append("Connects to " + network.joined(separator: ", ")) }
        if !files.isEmpty { lines.append("Changes files in " + files.joined(separator: ", ")) }
        if !actions.isEmpty { lines.append("Can change your Mac: " + actions.joined(separator: ", ") + " (asks each time)") }
        return lines.isEmpty ? ["Nothing beyond drawing its widgets"] : lines
    }
}
