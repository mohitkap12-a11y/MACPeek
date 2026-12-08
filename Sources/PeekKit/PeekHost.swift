import Foundation

/// Runs installed third-party peeks on demand: starts a peek's process the first time one of its widgets or tools is
/// needed, keeps it while it is used, and stops it after a quiet minute. A peek that crashes is restarted at most
/// three times in five minutes; after that its widgets show why.
public actor PeekHost {
    public struct Rendered: Equatable, Sendable {
        public var cards: [PeekCard]
        /// Set when the peek failed; `cards` then holds the last good render, if any.
        public var error: String?
        public var date: Date
    }

    private let store: PeekStore
    private let dataRoot: URL
    private let hostVersion: String
    private let sandbox: Bool
    private var processes: [String: PeekProcess] = [:]
    private var lastUsed: [String: Date] = [:]
    private var crashes: [String: [Date]] = [:]
    private var cache: [String: Rendered] = [:]
    private var stoppedVersions: [String: String] = [:]

    public init(store: PeekStore, dataRoot: URL = PeekHost.defaultDataRoot, hostVersion: String, sandbox: Bool = PeekSandbox.isAvailable) {
        self.store = store
        self.dataRoot = dataRoot
        self.hostVersion = hostVersion
        self.sandbox = sandbox
    }

    public static var defaultDataRoot: URL {
        PeekStore.defaultRoot.deletingLastPathComponent().appendingPathComponent("PeekData", isDirectory: true)
    }

    /// Renders one widget. Never throws: failures come back as a notice card (after the last good cards).
    public func render(peek id: String, widget: String, size: WidgetSize, surface: PeekProtocol.Surface = .home) async -> Rendered {
        let key = "\(id)/\(widget)/\(size.rawValue)/\(surface.rawValue)"
        do {
            let process = try await running(id)
            let cards = try await process.render(widget: widget, size: size, surface: surface)
            let rendered = Rendered(cards: cards, error: nil, date: Date())
            cache[key] = rendered
            return rendered
        } catch {
            let message = Self.message(error)
            var rendered = cache[key] ?? Rendered(cards: [], error: nil, date: Date())
            rendered.error = message
            return rendered
        }
    }

    /// Runs one of a peek's tools.
    public func tool(peek id: String, name: String, arguments: JSONValue) async throws -> PeekProtocol.ToolResult {
        let process = try await running(id)
        return try await process.tool(name, arguments: arguments)
    }

    /// Stops processes idle for longer than `idle` seconds. Call every half minute or so.
    public func reap(idle: TimeInterval = 60) async {
        let now = Date()
        for (id, used) in lastUsed where now.timeIntervalSince(used) > idle {
            await stop(id)
        }
    }

    public func stop(_ id: String) async {
        if let process = processes.removeValue(forKey: id) { await process.stop() }
        lastUsed.removeValue(forKey: id)
    }

    public func stopAll() async {
        for id in processes.keys { await stop(id) }
    }

    /// The last lines a peek logged.
    public func log(peek id: String) -> [String] { processes[id]?.log ?? [] }

    public var runningPeeks: [String] { processes.filter { $0.value.isRunning }.map(\.key).sorted() }

    private func running(_ id: String) async throws -> PeekProcess {
        lastUsed[id] = Date()
        if let process = processes[id], process.isRunning { return process }
        guard let peek = store.peek(id) else { throw RPCError(code: RPCError.unavailable, message: "\(id) is not installed.") }
        guard peek.isRunnable else {
            throw RPCError(code: RPCError.refused, message: peek.needsApproval ? "Review \(peek.manifest.name)'s permissions to turn it on."
                                                                               : "\(peek.manifest.name) is turned off.")
        }
        guard store.isIntact(peek) else {
            throw RPCError(code: RPCError.refused, message: "\(peek.manifest.name)'s files changed after install. Reinstall it.")
        }
        let recent = (crashes[id] ?? []).filter { Date().timeIntervalSince($0) < 300 }
        crashes[id] = recent
        if recent.count >= 3 {
            throw RPCError(code: RPCError.unavailable, message: "\(peek.manifest.name) keeps crashing. It is paused for a few minutes.")
        }
        let process = PeekProcess(configuration: .init(peek: peek, dataRoot: dataRoot, hostVersion: hostVersion, sandbox: sandbox))
        process.onExit { [weak self] status in
            guard status != 0, let self else { return }
            Task { await self.noteCrash(id) }
        }
        processes[id] = process
        try await process.start()
        return process
    }

    private func noteCrash(_ id: String) {
        crashes[id, default: []].append(Date())
    }

    static func message(_ error: Error) -> String {
        (error as? RPCError)?.message ?? (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    /// Runs a peek from a folder without installing it and renders every widget at every size it supports
    /// (`macpeek peek preview` and the `peek_preview` tool). The process is stopped afterwards.
    public static func preview(folder: URL, hostVersion: String, timeout: TimeInterval = 5) async throws -> [PreviewResult] {
        let manifest = try PeekManifest.decode(Data(contentsOf: folder.appendingPathComponent("peek.json")))
        guard let entry = manifest.entry else { throw RPCError(code: RPCError.invalidParams, message: "peek.json has no entry.") }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("macpeek-preview-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let process = PeekProcess(configuration: .init(executable: folder.appendingPathComponent(entry), arguments: manifest.arguments ?? [],
                                                       dataFolder: temporary, peekID: manifest.id, hostVersion: hostVersion))
        try await process.start(timeout: timeout)
        var results: [PreviewResult] = []
        for widget in manifest.widgets {
            for size in widget.sizes {
                do {
                    let cards = try await process.render(widget: widget.id, size: size, surface: .preview, timeout: timeout)
                    let unknownTools = Set(cards.flatMap(\.referencedTools)).subtracting(manifest.tools.map(\.name))
                    results.append(PreviewResult(widget: widget.id, size: size, cards: cards,
                                                 error: unknownTools.isEmpty ? nil : "Cards name tools missing from peek.json: \(unknownTools.sorted().joined(separator: ", "))"))
                } catch {
                    results.append(PreviewResult(widget: widget.id, size: size, cards: [], error: message(error)))
                }
            }
        }
        await process.stop()
        return results
    }

    public struct PreviewResult: Equatable, Sendable, Codable {
        public var widget: String
        public var size: WidgetSize
        public var cards: [PeekCard]
        public var error: String?
    }
}
