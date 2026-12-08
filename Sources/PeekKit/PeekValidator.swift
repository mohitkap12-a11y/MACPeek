import Foundation

/// Checks a manifest (and, given its folder, the files it names) before install, preview or submission.
/// Errors block install; warnings are shown.
public struct PeekValidator: Sendable {
    public struct Issue: Equatable, Sendable, CustomStringConvertible {
        public enum Severity: String, Sendable { case error, warning }
        public var severity: Severity
        /// Where: `id`, `widgets[0].sizes`, `entry`…
        public var field: String
        public var message: String
        public var description: String { "\(severity.rawValue): \(field): \(message)" }
    }

    /// Ids a third-party peek may not take (the built-ins).
    public var reservedIDs: Set<String>

    public init(reservedIDs: Set<String> = Set(BuiltinPeeks.all.map(\.id))) {
        self.reservedIDs = reservedIDs
    }

    public func validate(_ manifest: PeekManifest, folder: URL? = nil) -> [Issue] {
        var issues: [Issue] = []
        func error(_ field: String, _ message: String) { issues.append(Issue(severity: .error, field: field, message: message)) }
        func warning(_ field: String, _ message: String) { issues.append(Issue(severity: .warning, field: field, message: message)) }

        if manifest.schema > PeekManifest.currentSchema {
            error("schema", "Needs a newer MacPeek (schema \(manifest.schema); this MacPeek reads \(PeekManifest.currentSchema)).")
        }
        if !Self.isValidID(manifest.id) {
            error("id", "Use 2–64 lowercase letters, digits, dots or hyphens, starting with a letter or digit (e.g. com.you.brewpeek).")
        } else if !manifest.isBuiltIn && reservedIDs.contains(manifest.id) {
            error("id", "\(manifest.id) is a built-in peek. Pick another id.")
        }
        if manifest.name.trimmingCharacters(in: .whitespaces).isEmpty { error("name", "Give the peek a name.") }
        else if manifest.name.count > 40 { error("name", "Keep the name to 40 characters.") }
        if !Self.isValidVersion(manifest.version) { error("version", "Use a version like 1.0.0.") }
        if manifest.summary.trimmingCharacters(in: .whitespaces).isEmpty { error("summary", "Add a one-sentence summary.") }
        else if manifest.summary.count > 200 { warning("summary", "Keep the summary under 200 characters; it is cut in the gallery.") }
        if manifest.icon.isEmpty { warning("icon", "No icon given; MacPeek shows a puzzle piece.") }

        if !manifest.isBuiltIn {
            let entry = manifest.entry ?? ""
            if entry.isEmpty { error("entry", "Name the executable MacPeek runs.") }
            else if entry.hasPrefix("/") || entry.split(separator: "/").contains("..") {
                error("entry", "The entry must be a path inside the peek's folder, like bin/brewpeek.")
            } else if let folder {
                let url = folder.appendingPathComponent(entry)
                var isDirectory: ObjCBool = false
                if !FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) || isDirectory.boolValue {
                    error("entry", "\(entry) was not found. Build the peek first (swift build -c release).")
                } else if !FileManager.default.isExecutableFile(atPath: url.path) {
                    error("entry", "\(entry) is not executable (chmod +x).")
                }
            }
        }

        if !manifest.isBuiltIn && manifest.widgets.isEmpty && manifest.tools.isEmpty {
            error("widgets", "A peek needs at least one widget or one tool.")
        }
        if manifest.widgets.count > 8 { error("widgets", "At most 8 widgets.") }
        var widgetIDs = Set<String>()
        for (index, widget) in manifest.widgets.enumerated() {
            let field = "widgets[\(index)]"
            if !Self.isValidToken(widget.id) { error(field + ".id", "Use lowercase letters, digits, - or _.") }
            if !widgetIDs.insert(widget.id).inserted { error(field + ".id", "\(widget.id) is used twice.") }
            if widget.title.isEmpty { error(field + ".title", "Give the widget a title.") }
            if widget.sizes.isEmpty { error(field + ".sizes", "List at least one size: s, m, l, w or xl.") }
            if Set(widget.sizes).count != widget.sizes.count { warning(field + ".sizes", "A size is listed twice.") }
            if let refresh = widget.refresh, refresh < 1 { warning(field + ".refresh", "Refreshing faster than once a second is slowed to 1 s.") }
        }

        var toolNames = Set<String>()
        for (index, tool) in manifest.tools.enumerated() {
            let field = "tools[\(index)]"
            if !Self.isValidToolName(tool.name) { error(field + ".name", "Use lowercase letters, digits and _, starting with a letter (max 48).") }
            if !toolNames.insert(tool.name).inserted { error(field + ".name", "\(tool.name) is used twice.") }
            if tool.description.trimmingCharacters(in: .whitespaces).isEmpty {
                error(field + ".description", "Describe what the tool does; agents read it to decide when to call it.")
            }
            if let schema = tool.inputSchema, schema["type"]?.stringValue != "object" {
                error(field + ".inputSchema", "The input schema must be a JSON Schema with \"type\": \"object\".")
            }
            if tool.destructive && !manifest.permissions.actions.contains(tool.name) {
                error("permissions.actions", "\(tool.name) changes the Mac; list it in permissions.actions.")
            }
        }
        for action in manifest.permissions.actions where !manifest.tools.contains(where: { $0.name == action && $0.destructive }) {
            error("permissions.actions", "\(action) is not a destructive tool of this peek.")
        }
        for host in manifest.permissions.network where !Self.isValidHost(host) {
            error("permissions.network", "\(host) is not a host name (no scheme, path or bare *).")
        }
        for command in manifest.permissions.commands where command.trimmingCharacters(in: .whitespaces).isEmpty || command.contains(" ") {
            error("permissions.commands", "List each executable on its own, without arguments.")
        }
        for file in manifest.permissions.files where !(file.hasPrefix("/") || file.hasPrefix("~")) {
            error("permissions.files", "\(file) must be an absolute path or start with ~.")
        }
        if let homepage = manifest.homepage, URL(string: homepage)?.scheme?.hasPrefix("http") != true {
            warning("homepage", "Use an https:// link.")
        }
        return issues
    }

    public static func isValidID(_ id: String) -> Bool {
        id.range(of: "^[a-z0-9][a-z0-9.-]{1,63}$", options: .regularExpression) != nil && !id.hasSuffix(".") && !id.contains("..")
    }

    public static func isValidToken(_ token: String) -> Bool {
        token.range(of: "^[a-z0-9][a-z0-9_-]{0,47}$", options: .regularExpression) != nil
    }

    public static func isValidToolName(_ name: String) -> Bool {
        name.range(of: "^[a-z][a-z0-9_]{0,47}$", options: .regularExpression) != nil
    }

    public static func isValidVersion(_ version: String) -> Bool {
        version.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+([-+][0-9A-Za-z.-]+)?$", options: .regularExpression) != nil
    }

    public static func isValidHost(_ host: String) -> Bool {
        host.range(of: "^(\\*\\.)?([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\\.)*[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(:[0-9]{1,5})?$",
                   options: .regularExpression) != nil
    }

    /// Compares dotted versions numerically (`1.10.0` > `1.9.2`). Pre-release suffixes are ignored.
    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        func parts(_ value: String) -> [Int] {
            value.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map { $0.split(separator: ".").map { Int($0) ?? 0 } } ?? []
        }
        let left = parts(lhs), right = parts(rhs)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0, b = index < right.count ? right[index] : 0
            if a != b { return a < b ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}
