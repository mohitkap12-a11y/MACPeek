#if os(macOS)
import AppKit
import Combine
import PeekKit
import HomeKit
import ControlKit
import HomeWidgets
import RemoteAgent

/// Home: the layout, each widget's latest cards, and the refresh loop that runs only while Home is on screen.
@MainActor
final class HomeModel: ObservableObject {
    struct Tile: Equatable {
        var cards: [PeekCard]
        var error: String?
        var loading: Bool
    }

    @Published private(set) var layout: HomeLayout
    @Published private(set) var tiles: [String: Tile] = [:]
    @Published var isEditing = false
    /// A one-line result of the last action ("Freed port 3000"), shown briefly at the bottom of Home.
    @Published var toast: Toast?

    struct Toast: Equatable, Identifiable {
        let id = UUID()
        var text: String
        var isError: Bool
    }

    private let peeks: PeekController
    private let settings: AppSettings
    private let renderer: BuiltinWidgetRenderer
    private var loop: Task<Void, Never>?
    private var lastRender: [String: Date] = [:]
    private var observers: Set<AnyCancellable> = []

    init(peeks: PeekController, settings: AppSettings, readers: AgentReaders) {
        self.peeks = peeks
        self.settings = settings
        renderer = BuiltinWidgetRenderer(readers: readers)
        layout = peeks.homeStore.load()
        prune()
        // An agent or Settings → Home changed the layout: pick it up.
        peeks.$homeVersion.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.reloadLayout() }
        }
        .store(in: &observers)
    }

    var catalog: [PeekManifest] { peeks.catalog }

    func manifest(for peek: String) -> PeekManifest? { catalog.first { $0.id == peek } }

    func widget(_ item: HomeItem) -> PeekManifest.Widget? {
        manifest(for: item.peek)?.widgets.first { $0.id == item.widget }
    }

    // MARK: - Layout

    private func reloadLayout() {
        layout = peeks.homeStore.load()
        prune()
        refreshAll(force: true)
    }

    /// Drops widgets whose peek was removed or switched off, so Home never shows a hole.
    private func prune() {
        var available: [String: [PeekManifest.Widget]] = [:]
        for manifest in catalog { available[manifest.id] = manifest.widgets }
        var pruned = layout
        pruned.prune(available: available)
        if pruned != layout { commit(pruned) }
    }

    private func commit(_ new: HomeLayout) {
        layout = new
        do { try peeks.homeStore.save(new) } catch { show(error.localizedDescription, isError: true) }
    }

    func add(peek: String, widget: PeekManifest.Widget, size: WidgetSize? = nil) {
        var new = layout
        let id = new.add(peek: peek, widget: widget.id, size: size ?? widget.defaultSize)
        commit(new)
        Task { await render(id, force: true) }
    }

    func remove(_ id: String) {
        var new = layout
        new.remove(id)
        commit(new)
        tiles[id] = nil
    }

    func resize(_ id: String, to size: WidgetSize) {
        var new = layout
        new.resize(id, to: size)
        commit(new)
        Task { await render(id, force: true) }
    }

    func move(_ id: String, toColumn column: Int, row: Int) {
        var new = layout
        new.move(id, toColumn: column, row: row)
        commit(new)
    }

    func shift(_ id: String, by offset: Int) {
        var new = layout
        new.shift(id, by: offset)
        commit(new)
    }

    func reset() {
        commit(.standard)
        prune()
        refreshAll(force: true)
    }

    func compact() {
        var new = layout
        new.compact()
        commit(new)
    }

    // MARK: - Rendering

    /// Starts the refresh loop: every widget now, then each on its own interval (never faster than the refresh setting).
    func start() {
        guard loop == nil else { return }
        prune()
        refreshAll(force: true)
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await self?.tick()
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func tick() async {
        for item in layout.items { await render(item.id, force: false) }
    }

    func refreshAll(force: Bool) {
        let ids = layout.items.map(\.id)
        Task { for id in ids { await render(id, force: force) } }
    }

    private func interval(for item: HomeItem) -> TimeInterval {
        let base = settings.refreshInterval
        guard let refresh = widget(item)?.refresh else { return base }
        return max(base, min(max(refresh, 1), 3600))
    }

    private func render(_ id: String, force: Bool) async {
        guard let item = layout.item(id) else { return }
        if !force, let last = lastRender[id], Date().timeIntervalSince(last) < interval(for: item) { return }
        lastRender[id] = Date()
        if tiles[id] == nil { tiles[id] = Tile(cards: [], error: nil, loading: true) }
        if BuiltinPeeks.manifest(for: item.peek) != nil {
            let cards = await renderer.render(peek: item.peek, widget: item.widget, size: item.size)
            tiles[id] = Tile(cards: cards, error: nil, loading: false)
        } else {
            let rendered = await peeks.host.render(peek: item.peek, widget: item.widget, size: item.size)
            tiles[id] = Tile(cards: rendered.cards, error: rendered.error, loading: false)
        }
    }

    // MARK: - Actions

    /// A card's button or a list row's action. Built-in tools go through MacPeek's own tools (destructive ones are
    /// confirmed while "Confirm before kill" is on); a third-party peek's go to its process.
    func perform(peek: String, tool: String, arguments: JSONValue, itemID: String) {
        Task {
            do {
                let text: String
                let isError: Bool
                if BuiltinPeeks.manifest(for: peek) != nil {
                    let provider = peeks.builtinTools
                    let tools = await provider.tools()
                    guard let control = tools.first(where: { $0.name == tool }) else { throw ToolError("Unknown action \(tool).") }
                    if control.group == .act, settings.confirmBeforeKill {
                        let summary = await provider.summary(for: tool, arguments: arguments) ?? control.title
                        guard confirm(summary) else { return }
                    }
                    let output = try await provider.call(tool, arguments: arguments)
                    text = output.text
                    isError = output.isError
                } else {
                    let declared = manifest(for: peek)?.tools.first { $0.name == tool }
                    if declared?.destructive == true, settings.confirmBeforeKill {
                        guard confirm(declared?.description ?? tool) else { return }
                    }
                    let result = try await peeks.host.tool(peek: peek, name: tool, arguments: arguments)
                    text = result.text
                    isError = result.isError ?? false
                }
                show(text, isError: isError)
            } catch {
                show((error as? LocalizedError)?.errorDescription ?? "\(error)", isError: true)
            }
            await render(itemID, force: true)
        }
    }

    private func confirm(_ summary: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = summary
        alert.informativeText = "You can turn this question off in Settings → General (Confirm before kill)."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func show(_ text: String, isError: Bool) {
        let toast = Toast(text: text, isError: isError)
        self.toast = toast
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if self.toast?.id == toast.id { self.toast = nil }
        }
    }
}
#endif
