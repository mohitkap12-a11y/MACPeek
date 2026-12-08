#if os(macOS)
import AppKit
import Combine
import PeekKit
import HomeKit
import ControlKit
import ControlTools
import LookKit
import RemoteAgent

/// The plugin platform and the agent bridge in the app: installed peeks, the Home layout, the MCP server on the local
/// socket, its policy, approvals and activity log. One object, so the UI, the CLI and agents all go through the same
/// stores and tools.
@MainActor
final class PeekController: ObservableObject {
    nonisolated static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }

    let peekStore: PeekStore
    let host: PeekHost
    let homeStore: HomeStore
    let activity: ControlKit.ActivityLog
    private let settings: AppSettings
    private let readers: AgentReaders
    private let actions: AgentActions
    private var server: ControlServer?
    private var reaper: Timer?
    private let defaults = UserDefaults.standard

    /// Peeks installed in ~/Library/Application Support/MacPeek/Peeks.
    @Published private(set) var installed: [InstalledPeek] = []
    /// Built-in peeks the person switched off (their utilities and widgets disappear, their tools too).
    @Published private(set) var disabledBuiltins: Set<String>
    /// The newest peek waiting for review: "New peek ready · Review permissions · Enable".
    @Published var pendingReview: InstalledPeek?
    @Published var policy: ControlPolicy { didSet { savePolicy(); lockedPolicy.value = policy } }
    @Published private(set) var activityEntries: [ControlKit.ActivityLog.Entry] = []
    @Published private(set) var connectedClients = 0
    @Published private(set) var serverError: String?
    /// Bumped whenever the Home layout changes outside the Home screen (an agent, Settings → Home).
    @Published private(set) var homeVersion = 0

    /// The policy as the server thread reads it.
    private let lockedPolicy: Locked<ControlPolicy>
    private let lockedDisabled: Locked<Set<String>>

    init(settings: AppSettings, readers: AgentReaders, actions: AgentActions = .system()) {
        self.settings = settings
        self.readers = readers
        self.actions = actions
        let store = PeekStore()
        peekStore = store
        host = PeekHost(store: store, hostVersion: Self.appVersion)
        homeStore = HomeStore()
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacPeek", isDirectory: true)
        activity = ControlKit.ActivityLog(url: support.appendingPathComponent("activity.json"))
        let policy = UserDefaults.standard.data(forKey: "mcp.policy").flatMap { try? JSONDecoder().decode(ControlPolicy.self, from: $0) } ?? ControlPolicy()
        self.policy = policy
        lockedPolicy = Locked(policy)
        let disabled = Set(UserDefaults.standard.stringArray(forKey: "peeks.disabledBuiltins") ?? [])
        disabledBuiltins = disabled
        lockedDisabled = Locked(disabled)
        activityEntries = activity.entries
        activity.observe { [weak self] entries in
            Task { @MainActor in self?.activityEntries = entries }
        }
        reload()
    }

    // MARK: - Peeks

    func reload() {
        installed = peekStore.installed().sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
    }

    /// Every peek with widgets that can run now: enabled built-ins, then approved and enabled third-party peeks.
    var catalog: [PeekManifest] {
        BuiltinPeeks.all.filter { !disabledBuiltins.contains($0.id) } + installed.filter(\.isRunnable).map(\.manifest)
    }

    private func currentCatalog() -> [PeekManifest] { catalog }

    func isBuiltinEnabled(_ id: String) -> Bool { !disabledBuiltins.contains(id) }

    /// Keeps the utility list in step when an agent switches a built-in peek on or off.
    var onBuiltinChanged: ((String, Bool) -> Void)?

    func setBuiltin(_ id: String, enabled: Bool) {
        guard enabled == disabledBuiltins.contains(id) else { return }
        onBuiltinChanged?(id, enabled)
        if enabled { disabledBuiltins.remove(id) } else { disabledBuiltins.insert(id) }
        defaults.set(Array(disabledBuiltins).sorted(), forKey: "peeks.disabledBuiltins")
        lockedDisabled.value = disabledBuiltins
    }

    func approve(_ id: String) {
        do {
            _ = try peekStore.approve(id)
            _ = try peekStore.setEnabled(id, true)
        } catch { present(error) }
        if pendingReview?.id == id { pendingReview = nil }
        reload()
        homeVersion += 1
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        do { _ = try peekStore.setEnabled(id, enabled) } catch { present(error) }
        if !enabled { Task { await host.stop(id) } }
        reload()
        homeVersion += 1
    }

    func uninstall(_ id: String) {
        Task { await host.stop(id) }
        do { try peekStore.uninstall(id) } catch { present(error) }
        _ = try? homeStore.update { layout in
            for item in layout.items where item.peek == id { layout.remove(item.id) }
        }
        if pendingReview?.id == id { pendingReview = nil }
        reload()
        homeVersion += 1
    }

    /// Install from a folder the person picked (Settings → Peeks → Install from folder…).
    func installFromFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Install"
        panel.message = "Choose a peek's folder (the one with peek.json)."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let peek = try peekStore.install(from: url, source: .local)
            reload()
            pendingReview = peek
        } catch { present(error) }
    }

    func log(for id: String) async -> [String] { await host.log(peek: id) }

    // MARK: - Gallery

    @Published private(set) var gallery: [GalleryCatalog.Entry] = []
    @Published private(set) var galleryError: String?
    @Published private(set) var galleryInstalling: String?
    private let galleryClient = GalleryClient()

    func loadGallery() async {
        do {
            gallery = try await galleryClient.catalog().search(nil, hostVersion: Self.appVersion)
            galleryError = nil
        } catch {
            galleryError = (error as? LocalizedError)?.errorDescription ?? "The gallery could not be reached."
        }
    }

    /// Downloads, checks the pinned SHA-256, installs as Verified, then asks for review.
    func installFromGallery(_ entry: GalleryCatalog.Entry) async {
        galleryInstalling = entry.id
        defer { galleryInstalling = nil }
        do {
            let peek = try await galleryClient.install(entry, into: peekStore)
            await host.stop(peek.id)
            reload()
            pendingReview = peek
        } catch { present(error) }
    }

    // MARK: - Tools (the same ones agents use)

    /// The tools of MacPeek itself, for its own UI: a card's button runs these without an MCP approval (the person
    /// clicked it), but destructive ones are confirmed when "Confirm before kill" is on.
    var builtinTools: BuiltinToolProvider {
        let disabled = lockedDisabled
        return BuiltinToolProvider(readers: readers, actions: actions, disabledPeeks: { disabled.value })
    }

    private func makeProvider() -> ToolProvider {
        let settingsBackend = AppSettingsBackend(settings: settings)
        let disabled = lockedDisabled
        let store = peekStore
        let homeChanged: @Sendable (HomeLayout) -> Void = { [weak self] _ in
            Task { @MainActor in self?.homeVersion += 1 }
        }
        let catalogReader: @Sendable () async -> [PeekManifest] = { [weak self] in
            await self?.currentCatalog() ?? BuiltinPeeks.all
        }
        let peeks = PeekToolProvider(
            store: store, host: host, hostVersion: Self.appVersion,
            disabledBuiltins: { disabled.value },
            setBuiltin: { [weak self] id, enabled in Task { @MainActor in self?.setBuiltin(id, enabled: enabled) } },
            onInstalled: { [weak self] peek in
                Task { @MainActor in
                    self?.reload()
                    self?.pendingReview = peek
                }
            })
        return CombinedToolProvider([
            builtinTools,
            SettingsToolProvider(backend: settingsBackend),
            HomeToolProvider(store: homeStore, catalog: catalogReader, onChange: homeChanged),
            peeks,
        ])
    }

    // MARK: - MCP server

    func startServer() {
        guard server == nil else { return }
        let provider = makeProvider()
        let policy = lockedPolicy
        let log = activity
        let builtin = builtinTools
        let control = ControlServer(makeSession: {
            MCPServer(provider: provider, version: PeekController.appVersion, policy: { policy.value },
                      approver: { request in await PeekController.askApproval(request) }, log: log,
                      describe: { tool, arguments in
                          if let summary = await builtin.summary(for: tool.name, arguments: arguments) { return summary }
                          return arguments.objectValue?.isEmpty == false ? "\(tool.title) \(arguments.jsonText)" : tool.title
                      })
        })
        control.onConnectionsChanged = { [weak self] count in
            Task { @MainActor in self?.connectedClients = count }
        }
        do {
            try control.start()
            server = control
            serverError = nil
        } catch {
            serverError = error.localizedDescription
            Log.app.error("MCP socket failed: \(error.localizedDescription, privacy: .public)")
        }
        // Peeks that have not rendered for a minute are stopped; they start again when next shown.
        reaper = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [host] _ in
            Task { await host.reap(idle: 60) }
        }
    }

    func stopServer() {
        server?.stop()
        server = nil
        reaper?.invalidate()
        reaper = nil
        connectedClients = 0
    }

    func shutdown() {
        stopServer()
        let host = host
        let done = DispatchSemaphore(value: 0)
        Task.detached { await host.stopAll(); done.signal() }
        _ = done.wait(timeout: .now() + 2)
    }

    var socketPath: String { ControlServer.defaultSocketPath }

    private func savePolicy() {
        defaults.set(try? JSONEncoder().encode(policy), forKey: "mcp.policy")
    }

    /// "Codex wants to quit Xcode (pid 412)." Allow once or Deny, in front of everything.
    nonisolated static func askApproval(_ request: ApprovalRequest) async -> Bool {
        await MainActor.run {
            let alert = NSAlert()
            alert.messageText = "\(request.client) wants to \(request.summary.prefix(1).lowercased() + request.summary.dropFirst())"
            alert.informativeText = request.tool.group == .peeks
                ? "This changes which peeks are installed or running on this Mac."
                : "MacPeek asks every time an agent wants to change something. You can change this in Settings → AI & MCP."
            alert.alertStyle = request.tool.group == .act ? .warning : .informational
            alert.addButton(withTitle: "Allow")
            alert.addButton(withTitle: "Deny")
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertFirstButtonReturn
        }
    }

    // MARK: - Command-line tool

    /// The bundled `macpeek` (Contents/Helpers/macpeek).
    var bundledCLI: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/macpeek")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    static let cliLink = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/macpeek")

    var isCLIInstalled: Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: Self.cliLink.path)) == bundledCLI?.path
    }

    /// Links ~/.local/bin/macpeek to the bundled tool (no admin rights needed).
    func installCLI() {
        guard let cli = bundledCLI else { present(ToolError("This build has no command-line tool.")); return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.cliLink.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.destinationOfSymbolicLink(atPath: Self.cliLink.path)) != nil || fm.fileExists(atPath: Self.cliLink.path) {
                try fm.removeItem(at: Self.cliLink)
            }
            try fm.createSymbolicLink(at: Self.cliLink, withDestinationURL: cli)
            objectWillChange.send()
        } catch { present(error) }
    }

    private func present(_ error: Error) {
        let alert = NSAlert(error: error)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

/// A value read from the MCP server's threads and written on the main actor.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// Settings for agents: reads and writes AppSettings on the main thread.
final class AppSettingsBackend: SettingsBackend, @unchecked Sendable {
    private weak var settings: AppSettings?

    init(settings: AppSettings) { self.settings = settings }

    private func onMain<T>(_ work: @MainActor (AppSettings) throws -> T) throws -> T {
        if Thread.isMainThread {
            return try MainActor.assumeIsolated {
                guard let settings else { throw ToolError("MacPeek is shutting down.") }
                return try work(settings)
            }
        }
        return try DispatchQueue.main.sync {
            try MainActor.assumeIsolated {
                guard let settings else { throw ToolError("MacPeek is shutting down.") }
                return try work(settings)
            }
        }
    }

    func look() -> LookSettings { (try? onMain { $0.look }) ?? LookSettings() }

    func setLook(_ look: LookSettings) throws { try onMain { $0.look = look } }

    func value(_ setting: GeneralSetting) -> JSONValue {
        (try? onMain { settings -> JSONValue in
            switch setting {
            case .refreshInterval: return .number(settings.refreshInterval)
            case .confirmBeforeKill: return .bool(settings.confirmBeforeKill)
            case .notifications: return .bool(settings.showNotifications)
            case .alertsEnabled: return .bool(settings.alertsEnabled)
            case .historyEnabled: return .bool(settings.historyEnabled)
            case .launchAtLogin: return .bool(settings.launchAtLogin)
            case .menuBarShowsIcon: return .bool(settings.menuBarShowsIcon)
            case .groupAppHelpers: return .bool(settings.groupAppHelpers)
            }
        }) ?? .null
    }

    func set(_ setting: GeneralSetting, to value: JSONValue) throws {
        try onMain { settings in
            if setting.isNumber {
                guard let number = value.doubleValue else { throw ToolError("\(setting.rawValue) takes a number.") }
                settings.refreshInterval = min(max(number, 1), 10)
                return
            }
            guard let flag = value.boolValue else { throw ToolError("\(setting.rawValue) takes true or false.") }
            switch setting {
            case .refreshInterval: break
            case .confirmBeforeKill: settings.confirmBeforeKill = flag
            case .notifications: settings.showNotifications = flag
            case .alertsEnabled: settings.alertsEnabled = flag
            case .historyEnabled: settings.historyEnabled = flag
            case .launchAtLogin: settings.setLaunchAtLogin(flag)
            case .menuBarShowsIcon: settings.menuBarShowsIcon = flag
            case .groupAppHelpers: settings.groupAppHelpers = flag
            }
        }
    }
}
#endif
