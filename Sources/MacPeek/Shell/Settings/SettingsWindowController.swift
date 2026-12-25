#if os(macOS)
import AppKit
import SwiftUI
import Combine

/// The panes of the Settings window, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, menuBar, utilities, alerts, history, processes, remote, updates, privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .menuBar: return "Menu Bar"
        case .utilities: return "Utilities"
        case .alerts: return "Alerts"
        case .history: return "History"
        case .processes: return "Processes"
        case .remote: return "Remote Management"
        case .updates: return "Updates"
        case .privacy: return "Privacy"
        }
    }

    /// The shorter name in the sidebar, where a badge may sit beside it.
    var sidebarTitle: String { self == .remote ? "Remote" : title }

    var subtitle: String {
        switch self {
        case .general: return "Login, how often MacPeek refreshes, and the permissions it uses."
        case .appearance: return "Theme, accent and menu bar. Changes apply live."
        case .menuBar: return "What MacPeek shows in the menu bar, and how it looks."
        case .utilities: return "Choose which utilities appear in MacPeek."
        case .alerts: return "What MacPeek watches for, and when it tells you."
        case .history: return "The last 24 hours of readings, and what was running when something went wrong."
        case .processes: return "How process lists are grouped and how quitting works."
        case .remote: return "Let MacPeek Remote see, and if you allow, act on this Mac."
        case .updates: return "How MacPeek keeps itself, and your apps, up to date."
        case .privacy: return "What MacPeek reads, and what it never sends."
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintpalette"
        case .menuBar: return "menubar.rectangle"
        case .utilities: return "square.grid.2x2"
        case .alerts: return "bell.badge"
        case .history: return "chart.xyaxis.line"
        case .processes: return "list.bullet.rectangle"
        case .remote: return "dot.radiowaves.left.and.right"
        case .updates: return "arrow.triangle.2.circlepath"
        case .privacy: return "hand.raised"
        }
    }

    /// Words the sidebar's search matches, besides the title.
    var keywords: [String] {
        switch self {
        case .general: return ["login", "startup", "refresh", "interval"]
        case .appearance: return ["theme", "dark", "light", "mode", "accent", "colour", "color", "glass", "bento", "aurora", "graphite", "transparency", "density", "menu bar look", "colour-blind"]
        case .menuBar: return ["look", "capsule", "glow", "terminal", "traffic", "quiet", "trend", "sparkline", "readout", "cpu", "memory", "network", "gpu", "temperature", "icon", "colour", "color", "font", "style", "meter", "preset", "customize", "customise"]
        case .utilities: return ["peek", "enable", "disable", "manage"]
        case .alerts: return ["notification", "runaway", "leak", "pressure", "swap", "hot", "thermal"]
        case .history: return ["24 hours", "chart", "delete", "incidents", "crash", "panic", "restart"]
        case .processes: return ["kill", "quit", "helper", "group", "confirm"]
        case .remote: return ["account", "relay", "tunnel", "ssh", "anywhere", "permissions", "actions", "installs", "fingerprint"]
        case .updates: return ["sparkle", "version", "preview", "beta", "updatepeek", "administrator", "admin", "password", "homebrew", "npm", "macos"]
        case .privacy: return ["telemetry", "network", "data"]
        }
    }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return true }
        return title.lowercased().contains(query) || keywords.contains { $0.contains(query) }
    }
}

/// MacPeek's Settings window: one window, a sidebar of panes, following the theme chosen in General.
@MainActor
final class SettingsWindowController: NSObject, ObservableObject, NSWindowDelegate {
    static let defaultSize = NSSize(width: 820, height: 640)
    static let minimumSize = NSSize(width: 700, height: 500)

    @Published var pane: SettingsPane = .general

    private var window: NSWindow?
    private let settings: AppSettings
    private let makeContent: (SettingsWindowController) -> AnyView
    private var observers: Set<AnyCancellable> = []

    init(settings: AppSettings, makeContent: @escaping (SettingsWindowController) -> AnyView) {
        self.settings = settings
        self.makeContent = makeContent
        super.init()
        settings.resolvedAppearancePublisher.sink { [weak self] mode in self?.window?.appearance = mode.nsAppearance }.store(in: &observers)
    }

    var isOpen: Bool { window?.isVisible == true }

    /// Opens the window on `pane`, or brings it forward and switches to `pane` when already open.
    func open(_ pane: SettingsPane = .general) {
        self.pane = pane
        let window = self.window ?? makeWindow()
        self.window = window
        window.appearance = settings.resolvedAppearance.nsAppearance
        if !window.isVisible { window.center() }
        // MacPeek has no Dock icon, so it must be brought forward for its window to be seen.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "MacPeek Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = Self.minimumSize
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenNone)
        window.delegate = self
        // Clear, so the glass themes can show the desktop through the window; the content draws its own backdrop.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = NSHostingView(rootView: makeContent(self))
        window.setContentSize(Self.defaultSize)
        // Remembers where the person put the window, and its size, across launches.
        window.setFrameAutosaveName("MacPeekSettings")
        return window
    }

    /// For the snapshot check: the window's content alone, at a given size.
    func makeContentView() -> AnyView { makeContent(self) }
}
#endif
