import Foundation
import PeekKit
import ControlKit

/// Building, installing and running peeks from an agent, plus every installed peek's own tools.
public struct PeekToolProvider: ToolProvider {
    let store: PeekStore
    let host: PeekHost
    let hostVersion: String
    /// Built-in peeks the person switched off.
    let disabledBuiltins: @Sendable () -> Set<String>
    let setBuiltin: @Sendable (_ id: String, _ enabled: Bool) -> Void
    /// After an install: the app shows "New peek ready · Review permissions · Enable".
    let onInstalled: @Sendable (InstalledPeek) -> Void
    /// The reviewed-peek gallery (hash-pinned packages).
    let gallery: GalleryClient

    public init(store: PeekStore, host: PeekHost, hostVersion: String, disabledBuiltins: @escaping @Sendable () -> Set<String>,
                setBuiltin: @escaping @Sendable (String, Bool) -> Void, onInstalled: @escaping @Sendable (InstalledPeek) -> Void,
                gallery: GalleryClient = GalleryClient()) {
        self.gallery = gallery
        self.store = store
        self.host = host
        self.hostVersion = hostVersion
        self.disabledBuiltins = disabledBuiltins
        self.setBuiltin = setBuiltin
        self.onInstalled = onInstalled
    }

    /// `com.you.brew-outdated` + `upgrade` → `brew_outdated__upgrade`.
    public static func toolName(peek: String, tool: String) -> String {
        let last = peek.split(separator: ".").last.map(String.init) ?? peek
        let slug = String(last.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }.prefix(24))
        return "\(slug)__\(tool)"
    }

    private static let folder: JSONValue = ["type": "string", "description": "Absolute path of the peek's folder (where peek.json is)."]
    private static let id: JSONValue = ["type": "string", "description": "The peek's id, e.g. com.you.brewpeek or portpeek."]

    public func tools() async -> [ControlTool] {
        var tools = [
            ControlTool(name: "peeks_list", description: "Every peek (built-in and installed) with whether it is on, its widgets, tools and permissions.",
                        group: .read, peek: BuiltinPeeks.systemID),
            ControlTool(name: "peek_scaffold", title: "Create a new peek",
                        description: "Create a new MacPeek peek (Swift package) in an empty folder, with peek.json, a starter widget and tool, build.sh and AGENTS.md. Read AGENTS.md next.",
                        inputSchema: ["type": "object", "properties": [
                            "folder": Self.folder,
                            "id": ["type": "string", "description": "Reverse-DNS id, lowercase, e.g. com.you.brewpeek."],
                            "name": ["type": "string"], "summary": ["type": "string", "description": "One sentence."],
                            "icon": ["type": "string", "description": "SF Symbol name."],
                        ], "required": ["folder", "id"]],
                        group: .settings, peek: BuiltinPeeks.systemID),
            ControlTool(name: "peek_validate", description: "Check a peek folder: peek.json, the built executable, tools and permissions. Returns errors and warnings.",
                        inputSchema: ["type": "object", "properties": ["folder": Self.folder], "required": ["folder"]],
                        group: .read, peek: BuiltinPeeks.systemID),
            ControlTool(name: "peek_preview", description: "Run a built peek without installing it and render every widget at every size; returns the cards or errors.",
                        inputSchema: ["type": "object", "properties": ["folder": Self.folder], "required": ["folder"]],
                        group: .settings, peek: BuiltinPeeks.systemID),
            ControlTool(name: "peek_install", title: "Install a peek",
                        description: "Install (or update) a built peek from a folder. MacPeek then shows it to the person to review permissions and turn on.",
                        inputSchema: ["type": "object", "properties": ["folder": Self.folder], "required": ["folder"]],
                        group: .peeks, peek: BuiltinPeeks.systemID),
            ControlTool(name: "gallery_search", title: "Search the peek gallery",
                        description: "Search the MacPeek gallery of reviewed peeks (each pinned to the SHA-256 of the reviewed package). Returns ids to pass to gallery_install.",
                        inputSchema: ["type": "object", "properties": ["query": ["type": "string", "description": "Words to match; omit to list all."]]],
                        group: .read, peek: BuiltinPeeks.systemID),
            ControlTool(name: "gallery_install", title: "Install a gallery peek",
                        description: "Download a gallery peek, check it against its pinned SHA-256 and install it as Verified. MacPeek then asks the person to review its permissions.",
                        inputSchema: ["type": "object", "properties": ["id": Self.id], "required": ["id"]],
                        group: .peeks, peek: BuiltinPeeks.systemID),
            ControlTool(name: "peek_enable", description: "Turn a peek on. A third-party peek must have its permissions approved in MacPeek first.",
                        inputSchema: ["type": "object", "properties": ["id": Self.id], "required": ["id"]], group: .peeks, peek: BuiltinPeeks.systemID),
            ControlTool(name: "peek_disable", description: "Turn a peek off (its widgets and tools disappear).",
                        inputSchema: ["type": "object", "properties": ["id": Self.id], "required": ["id"]], group: .peeks, peek: BuiltinPeeks.systemID),
            ControlTool(name: "peek_uninstall", description: "Remove an installed third-party peek and its files.",
                        inputSchema: ["type": "object", "properties": ["id": Self.id], "required": ["id"]], group: .peeks, peek: BuiltinPeeks.systemID),
        ]
        for peek in store.installed() where peek.isRunnable {
            for tool in peek.manifest.tools {
                tools.append(ControlTool(name: Self.toolName(peek: peek.id, tool: tool.name), title: "\(peek.manifest.name): \(tool.name)",
                                         description: "[\(peek.manifest.name) peek] \(tool.description)",
                                         inputSchema: tool.inputSchema ?? ["type": "object", "properties": [:]],
                                         group: tool.destructive ? .act : .read, peek: peek.id))
            }
        }
        return tools
    }

    public func call(_ name: String, arguments: JSONValue) async throws -> ToolOutput {
        func folder() throws -> URL {
            guard let path = arguments["folder"]?.stringValue, !path.isEmpty else { throw ToolError.missing("folder") }
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        func peekID() throws -> String {
            guard let id = arguments["id"]?.stringValue else { throw ToolError.missing("id") }
            return id
        }
        switch name {
        case "peeks_list":
            let disabled = disabledBuiltins()
            var rows: [JSONValue] = BuiltinPeeks.all.map { manifest in
                ["id": .string(manifest.id), "name": .string(manifest.name), "builtIn": true, "enabled": .bool(!disabled.contains(manifest.id)),
                 "widgets": .array(manifest.widgets.map { .string($0.id) }), "tools": .array(manifest.tools.map { .string($0.name) })]
            }
            for peek in store.installed() {
                rows.append(["id": .string(peek.id), "name": .string(peek.manifest.name), "builtIn": false, "version": .string(peek.manifest.version),
                             "enabled": .bool(peek.record.enabled), "needsReview": .bool(peek.needsApproval),
                             "verified": .bool(peek.record.verified), "source": .string(peek.record.source.rawValue),
                             "permissions": (try? JSONValue.encode(peek.manifest.permissions)) ?? .null,
                             "widgets": .array(peek.manifest.widgets.map { .string($0.id) }),
                             "tools": .array(peek.manifest.tools.map { .string(Self.toolName(peek: peek.id, tool: $0.name)) })])
            }
            return ToolOutput(text: "\(rows.count) peeks.", data: ["peeks": .array(rows)])
        case "peek_scaffold":
            guard let id = arguments["id"]?.stringValue else { throw ToolError.missing("id") }
            let options = PeekScaffold.Options(id: id, name: arguments["name"]?.stringValue, summary: arguments["summary"]?.stringValue,
                                               icon: arguments["icon"]?.stringValue ?? "puzzlepiece.extension")
            let target = try folder()
            do {
                let files = try PeekScaffold.write(options, to: target)
                return ToolOutput(text: "Created \(options.name) in \(target.path). Read AGENTS.md, edit Sources/\(options.targetName)/main.swift and peek.json, run ./build.sh, then peek_validate, peek_preview and peek_install.",
                                  data: ["folder": .string(target.path), "files": .array(files.map { .string($0) })])
            } catch let error as PeekScaffold.ScaffoldError {
                throw ToolError(error.errorDescription ?? "\(error)")
            }
        case "peek_validate":
            let target = try folder()
            let (manifest, issues) = try inspect(target)
            let errors = issues.filter { $0.severity == .error }
            let text = errors.isEmpty ? "\(manifest.name) \(manifest.version) is valid\(issues.isEmpty ? "" : " with \(issues.count) warning(s)")."
                                      : "\(errors.count) problem(s) to fix before installing."
            return ToolOutput(text: text, data: ["valid": .bool(errors.isEmpty),
                                                 "issues": .array(issues.map { ["severity": .string($0.severity.rawValue), "field": .string($0.field), "message": .string($0.message)] }),
                                                 "permissions": .array(manifest.permissions.descriptions.map { .string($0) })],
                              isError: !errors.isEmpty)
        case "peek_preview":
            let target = try folder()
            let (_, issues) = try inspect(target)
            if let error = issues.first(where: { $0.severity == .error }) { return .failure("Fix this first: \(error.description)") }
            let results = try await PeekHost.preview(folder: target, hostVersion: hostVersion)
            let failures = results.filter { $0.error != nil }
            let lines = results.map { result in
                "\(result.widget) [\(result.size.rawValue)]: " + (result.error ?? result.cards.map(\.plainText).joined(separator: " · "))
            }
            return ToolOutput(text: (failures.isEmpty ? "Every widget rendered." : "\(failures.count) render(s) failed.") + "\n" + lines.joined(separator: "\n"),
                              data: ["renders": try JSONValue.encode(results)], isError: !failures.isEmpty)
        case "gallery_search":
            let catalog: GalleryCatalog
            do { catalog = try await gallery.catalog() } catch { return .failure((error as? LocalizedError)?.errorDescription ?? "\(error)") }
            let entries = catalog.search(arguments["query"]?.stringValue, hostVersion: hostVersion)
            let installed = Dictionary(uniqueKeysWithValues: store.installed().map { ($0.id, $0.manifest.version) })
            let rows: [JSONValue] = entries.map { entry in
                ["id": .string(entry.id), "name": .string(entry.name), "version": .string(entry.version), "author": .string(entry.author),
                 "summary": .string(entry.summary), "installedVersion": installed[entry.id].map { .string($0) } ?? .null,
                 "permissions": .array(entry.permissions.descriptions.map { .string($0) })]
            }
            let text = entries.isEmpty ? "No gallery peeks match."
                : entries.map { "\($0.name) (\($0.id)) \($0.version) by \($0.author): \($0.summary)" }.joined(separator: "\n")
            return ToolOutput(text: text, data: ["peeks": .array(rows)])
        case "gallery_install":
            let id = try peekID()
            do {
                let catalog = try await gallery.catalog()
                guard let entry = catalog.entry(id) else { throw GalleryError.notInGallery(id) }
                let peek = try await gallery.install(entry, into: store)
                await host.stop(peek.id)
                onInstalled(peek)
                return ToolOutput(text: "Installed \(peek.manifest.name) \(peek.manifest.version) from the gallery (Verified). It stays off until the person reviews its permissions in MacPeek.",
                                  data: ["id": .string(peek.id), "needsReview": .bool(peek.needsApproval), "sha256": .string(peek.record.sha256)])
            } catch let error as LocalizedError {
                return .failure(error.errorDescription ?? "Install failed.")
            }
        case "peek_install":
            let target = try folder()
            do {
                let peek = try store.install(from: target, source: .local)
                await host.stop(peek.id)
                onInstalled(peek)
                let text = peek.isRunnable ? "Updated \(peek.manifest.name) to \(peek.manifest.version); it is on."
                    : "Installed \(peek.manifest.name) \(peek.manifest.version). MacPeek is showing “New peek ready” so the person can review its permissions and turn it on."
                return ToolOutput(text: text, data: ["id": .string(peek.id), "enabled": .bool(peek.isRunnable), "needsReview": .bool(peek.needsApproval)])
            } catch let error as PeekStoreError {
                throw ToolError(error.errorDescription ?? "\(error)")
            }
        case "peek_enable", "peek_disable":
            let id = try peekID()
            let enable = name == "peek_enable"
            if BuiltinPeeks.manifest(for: id) != nil {
                setBuiltin(id, enable)
                return ToolOutput(text: "\(id) is \(enable ? "on" : "off").")
            }
            do {
                let peek = try store.setEnabled(id, enable)
                if !enable { await host.stop(id) }
                return ToolOutput(text: "\(peek.manifest.name) is \(enable ? "on" : "off").")
            } catch let error as PeekStoreError {
                throw ToolError(error.errorDescription ?? "\(error)")
            }
        case "peek_uninstall":
            let id = try peekID()
            guard BuiltinPeeks.manifest(for: id) == nil else { throw ToolError("\(id) is built in; use peek_disable.") }
            await host.stop(id)
            do { try store.uninstall(id) } catch let error as PeekStoreError { throw ToolError(error.errorDescription ?? "\(error)") }
            return ToolOutput(text: "Removed \(id).")
        default:
            for peek in store.installed() where peek.isRunnable {
                guard let tool = peek.manifest.tools.first(where: { Self.toolName(peek: peek.id, tool: $0.name) == name }) else { continue }
                do {
                    let result = try await host.tool(peek: peek.id, name: tool.name, arguments: arguments)
                    return ToolOutput(text: result.text, data: result.data, isError: result.isError ?? false)
                } catch let error as RPCError {
                    return .failure(error.message)
                }
            }
            throw ToolError("Unknown tool \(name).")
        }
    }

    private func inspect(_ folder: URL) throws -> (PeekManifest, [PeekValidator.Issue]) {
        do {
            return try store.inspect(folder: folder)
        } catch {
            throw ToolError("Could not read \(folder.appendingPathComponent("peek.json").path): \(error.localizedDescription)")
        }
    }
}
