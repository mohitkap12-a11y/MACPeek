#if os(macOS)
import Foundation
import Combine
import AppKit
import RemoteAgent
import RemoteCrypto
import RemoteProtocol
import VitalsKit
import RunbookKit

/// The app's side of Remote management. Off by default: until the person turns it on nothing is created, nothing
/// listens and nothing is advertised. Turning it off stops the listener and ends every connection at once.
///
/// "Allow from anywhere" is a second switch, also off by default: while it is on and this Mac is in a MacPeek Remote
/// account, the Mac keeps one outbound connection to the relay so the account's devices reach it from any network.
@MainActor
final class RemoteManagementController: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var allowActions: Bool
    @Published private(set) var allowFromAnywhere: Bool
    /// "Allow installs": batches of Homebrew packages, Ollama models and container images from the account's devices.
    @Published private(set) var allowInstalls: Bool
    /// "Allow admin installs": batches may also install macOS updates, and casks and npm packages that need administrator
    /// rights, through MacPeek's bundled helper (`AdminInstallsHelper`). Off by default; turning it on needs an
    /// administrator's approval in System Settings, and it works only with "Allow installs" and "Allow actions" on.
    @Published private(set) var allowAdminInstalls: Bool
    /// "Allow runbooks" (MacPeek Remote Ultra): saved scripts from the account's devices, run as this user. Off by default.
    @Published private(set) var allowRunbooks: Bool
    /// The runbook running on this Mac now, for the menu's Stop.
    @Published private(set) var runningRunbook: RunbookStatus?
    @Published private(set) var adminHelperStatus: AdminInstallsHelper.Status = .off
    /// "Allow tunnels" (MacPeek Remote Pro and Ultra): off until the person turns it on, then SSH only until they choose more.
    @Published private(set) var tunnels: TunnelPolicy
    @Published private(set) var relayStatus: RelayClient.Status = .off
    /// "Add to my account" (AccountJoinFlow), shown in Settings while this Mac is in no account.
    @Published private(set) var joinPhase: AccountJoinFlow.Phase = .idle
    @Published private(set) var snapshot: AgentState.Snapshot?
    @Published private(set) var listenerStatus: BonjourListener.Status = .stopped
    @Published private(set) var error: String?

    private let defaults: UserDefaults
    private var state: AgentState?
    private var listener: BonjourListener?
    private var relay: RelayClient?
    private var network: NetworkWatcher?
    /// Tells the relay before the Mac sleeps, for MacPeek Remote's offline watch.
    private var sleepWatcher: SystemSleepWatcher?
    private var handler: RequestHandler?
    private var identity: DeviceIdentity?
    private var joinFlow: AccountJoinFlow?
    private var joinWork: Task<Void, Never>?
    private let notifications = NotificationService()
    /// The Mac's own alerts, history and sensors, served to the account's devices.
    private let vitals: VitalsMonitor?

    init(defaults: UserDefaults = .standard, vitals: VitalsMonitor? = nil) {
        self.defaults = defaults
        self.vitals = vitals
        isEnabled = defaults.bool(forKey: "remote.enabled")
        allowActions = defaults.bool(forKey: "remote.allowActions")
        allowFromAnywhere = defaults.bool(forKey: "remote.allowFromAnywhere")
        allowInstalls = defaults.bool(forKey: "remote.allowInstalls")
        allowAdminInstalls = defaults.bool(forKey: AdminInstallsHelper.defaultsKey)
        allowRunbooks = defaults.bool(forKey: "remote.allowRunbooks")
        adminHelperStatus = AdminInstallsHelper.status
        tunnels = defaults.data(forKey: "remote.tunnels").flatMap { try? JSONDecoder().decode(TunnelPolicy.self, from: $0) } ?? .off
        vitals?.remoteIsOn = isEnabled
        if isEnabled { start() }
    }

    /// One line on what Remote management is doing now, for Settings.
    var statusText: String {
        guard isEnabled else { return "Off" }
        switch listenerStatus {
        case .listening:
            return relayStatus == .connected ? "On · local network and anywhere" : "On · listening on the local network"
        case .starting: return "Starting…"
        case .failed(let message): return "Not listening: \(message)"
        case .stopped: return "On"
        }
    }

    var settings: RemoteSettings {
        RemoteSettings(isEnabled: isEnabled, allowActions: allowActions, allowFromAnywhere: allowFromAnywhere, tunnels: tunnels,
                       allowInstalls: allowInstalls,
                       // Told to consoles only once the helper is approved and running: before that nothing could run.
                       allowAdminInstalls: allowAdminInstalls && adminHelperStatus == .on,
                       allowRunbooks: allowRunbooks)
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        vitals?.remoteIsOn = enabled
        defaults.set(enabled, forKey: "remote.enabled")
        if enabled { start() } else { stop() }
    }

    func setAllowActions(_ allow: Bool) {
        allowActions = allow
        defaults.set(allow, forKey: "remote.allowActions")
        let settings = settings
        Task { await state?.update(settings) }
        if !allow { stopRunbooks(reason: "Actions were turned off on this Mac.") }
    }

    /// Turning it off stops a runbook that is running.
    func setAllowRunbooks(_ allow: Bool) {
        guard allow != allowRunbooks else { return }
        allowRunbooks = allow
        defaults.set(allow, forKey: "remote.allowRunbooks")
        let settings = settings
        Task { await state?.update(settings) }
        if !allow { stopRunbooks(reason: "Runbooks were turned off on this Mac.") }
    }

    /// The menu's Stop, and switching runbooks or Remote management off.
    func stopRunbooks(reason: String = "Stopped on this Mac.") {
        guard let handler else { return }
        Task { await handler.stopRunbooks(reason: reason) }
    }

    func setAllowInstalls(_ allow: Bool) {
        guard allow != allowInstalls else { return }
        allowInstalls = allow
        defaults.set(allow, forKey: "remote.allowInstalls")
        let settings = settings
        Task { await state?.update(settings) }
    }

    /// Turns admin installs on (registers the helper; macOS asks an administrator to approve it) or off (unregisters it).
    func setAllowAdminInstalls(_ allow: Bool) {
        guard allow != allowAdminInstalls else { return }
        if allow {
            do {
                try AdminInstallsHelper.turnOn()
            } catch {
                adminHelperStatus = AdminInstallsHelper.status
                self.error = "macOS did not register MacPeek's admin helper: \(error.localizedDescription) Check that MacPeek is in Applications, then try again; System Settings ▸ General ▸ Login Items shows whether MacPeek may run in the background."
                return
            }
        } else {
            Task { await AdminInstallsHelper.turnOff(); self.refreshAdminHelper() }
        }
        allowAdminInstalls = allow
        defaults.set(allow, forKey: AdminInstallsHelper.defaultsKey)
        error = nil
        refreshAdminHelper()
    }

    /// Reads the helper's state again (after the person approves it in System Settings, for one) and tells consoles.
    func refreshAdminHelper() {
        let status = AdminInstallsHelper.status
        // The person removed the helper in System Settings: the switch follows.
        if allowAdminInstalls, status == .off {
            allowAdminInstalls = false
            defaults.set(false, forKey: AdminInstallsHelper.defaultsKey)
        }
        adminHelperStatus = status
        let settings = settings
        Task { await state?.update(settings) }
    }

    func setTunnels(_ policy: TunnelPolicy) {
        guard policy != tunnels else { return }
        tunnels = policy
        defaults.set(try? JSONEncoder().encode(policy), forKey: "remote.tunnels")
        let settings = settings
        Task { await state?.update(settings) }
    }

    /// Closes one open tunnel (Settings, or the menu bar icon's menu).
    func closeTunnel(_ id: UUID) {
        Task { await state?.closeTunnel(id) }
    }

    func setAllowFromAnywhere(_ allow: Bool) {
        guard allow != allowFromAnywhere else { return }
        allowFromAnywhere = allow
        defaults.set(allow, forKey: "remote.allowFromAnywhere")
        let settings = settings
        Task {
            await state?.update(settings)
            await refresh()
        }
    }

    /// Starts "Add to my account": asks the service, opens the sign-in page in the browser, then checks every few seconds
    /// until a console of the account approves (or the request ends).
    func startJoin() {
        guard isEnabled, let state, let identity else { return }
        joinWork?.cancel()
        let facts = DeviceFacts(host: MacServices.app, version: Self.appVersion, settings: settings,
                                previewBuilds: UserDefaults.standard.bool(forKey: DeviceFacts.previewBuildsKey))
        let flow = AccountJoinFlow(state: state, identity: identity, name: Self.deviceName, facts: facts,
                                   http: URLSessionAccountHTTP()) { [weak self] phase in
            let controller = self
            Task { @MainActor in controller?.joinChanged(phase) }
        }
        joinFlow = flow
        joinWork = Task {
            await flow.start()
            if case .signIn(let url) = await flow.phase { NSWorkspace.shared.open(url) }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                await flow.poll()
                switch await flow.phase {
                case .signIn, .waitingForApproval: continue
                default: return
                }
            }
        }
    }

    func openJoinPage(_ url: URL) { NSWorkspace.shared.open(url) }

    /// The person changed their mind.
    func cancelJoin() {
        joinWork?.cancel()
        joinWork = nil
        let flow = joinFlow
        joinFlow = nil
        joinPhase = .idle
        Task { await flow?.cancel() }
    }

    private func joinChanged(_ phase: AccountJoinFlow.Phase) {
        guard joinFlow != nil else { return }
        joinPhase = phase
        if case .joined(let account) = phase {
            // The point of adding a Mac from the Mac: its account reaches it from anywhere. Settings says so.
            setAllowFromAnywhere(true)
            notifications.notify(title: "This Mac is in \(account)'s account",
                                 body: "Its devices can now reach it from anywhere through MacPeek's encrypted relay. Turn this off in MacPeek ▸ Settings ▸ Remote Management.")
        }
    }

    func setAccountRole(_ role: ConsoleRole) { Task { await state?.setWorkspaceRoleCap(role) } }
    func leaveAccount() { Task { await state?.leaveWorkspace() } }

    private func start() {
        do {
            let state = try self.state ?? makeState()
            self.state = state
            let settings = settings
            let handler = self.handler ?? RequestHandler(readers: makeReaders(), actions: .system(), agentVersion: Self.appVersion,
                                                         batches: AdminInstallsHelper.batchRunner())
            self.handler = handler
            Task {
                await handler.runbooks.setObserver { [weak self] running in
                    Task { @MainActor in self?.runningRunbook = running }
                }
            }
            let listener = BonjourListener(state: state, handler: handler, name: Self.deviceName) { [weak self] status in
                let controller = self
                Task { @MainActor in controller?.listenerStatus = status }
            }
            self.listener = listener
            watchNetwork()
            Task {
                await state.update(settings)
                // Switched off (or restarted) while the settings were applied: never start a listener nothing can stop.
                guard self.listener === listener, self.isEnabled else { return }
                listener.start()
                await refresh()
            }
            error = nil
        } catch {
            self.error = "Could not load this Mac's identity from the Keychain."
            isEnabled = false
            vitals?.remoteIsOn = false
            defaults.set(false, forKey: "remote.enabled")
        }
    }

    /// The Kits' readers, plus what only the app knows: its history and alerts (while the person has them on) and the
    /// sensor reader it already holds.
    private func makeReaders() -> AgentReaders {
        var readers = AgentReaders.system()
        guard let vitals else { return readers }
        let sensors = vitals.sensorReader
        readers.sensors = { sensors.read() }
        // The monitor lives as long as the app.
        readers.vitalsHistory = { since, count in
            try await MainActor.run {
                guard vitals.historyEnabled else { throw RemoteError(.unavailable, "History is turned off on this Mac.") }
                return vitals.history.points(since: since, maximumCount: count)
            }
        }
        readers.alerts = {
            try await MainActor.run {
                guard vitals.alertsEnabled else { throw RemoteError(.unavailable, "Alerts are turned off on this Mac.") }
                return vitals.recentAlerts
            }
        }
        readers.incidents = vitals.incidents
        readers.historyAndAlerts = { await MainActor.run { (history: vitals.historyEnabled, alerts: vitals.alertsEnabled) } }
        return readers
    }

    private func stop() {
        stopRunbooks(reason: "Remote management was turned off on this Mac.")
        listener?.stop()
        listener = nil
        network?.stop()
        network = nil
        sleepWatcher?.stop()
        sleepWatcher = nil
        stopRelay()
        cancelJoin()
        let settings = settings
        Task {
            await state?.update(settings)
            await refresh()
        }
    }

    /// When the network comes back or changes, the relay connects again at once (its old socket may be on a network
    /// that is gone, and its back-off may have grown while offline) and a listener that failed listens again.
    private func watchNetwork() {
        guard network == nil else { return }
        let network = NetworkWatcher { [weak self] _ in
            let controller = self
            Task { @MainActor in controller?.networkChanged() }
        }
        self.network = network
        network.start()
        let sleepWatcher = SystemSleepWatcher { [weak self] in
            let controller = self
            let relay = await MainActor.run { controller?.relay }
            await relay?.willSleep()
        }
        self.sleepWatcher = sleepWatcher
        sleepWatcher.start()
    }

    private func networkChanged() {
        guard isEnabled else { return }
        listener?.restartIfFailed()
        if let relay { Task { await relay.reconnectNow() } }
    }

    private func makeState() throws -> AgentState {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacPeek/Remote", isDirectory: true)
        let store = FileAgentStore(directory: directory)
        // This Mac was set up from another one (Migration Assistant, a Time Machine restore), which copied that Mac's key
        // and its account. The account is the other Mac's: it is dropped before this Mac's own key is saved, so a failure
        // here keeps the copied key and the next launch tries again.
        var copiedAccount: WorkspaceMembership?
        let loaded = try KeychainIdentityStore().loadOrCreateForThisMac(name: Self.deviceName) {
            copiedAccount = try? store.loadMembership()
            try store.saveMembership(nil)
        }
        let identity = loaded.identity
        self.identity = identity
        if loaded.replacedCopiedIdentity, let copiedAccount {
            notifications.notify(title: "Add this Mac to your account",
                                 body: "This Mac was set up from another Mac, so it was using that Mac's identity. It has its own now: choose Add to my account in MacPeek ▸ Settings ▸ Remote Management to add it to \(copiedAccount.name)'s account.")
        }
        let state = AgentState(identity: identity, store: store)
        Task {
            await state.setOnChange { [weak self] in
                let controller = self
                Task { @MainActor in await controller?.refresh() }
            }
        }
        return state
    }

    private func refresh() async {
        let before = snapshot?.membership
        snapshot = await state?.snapshot()
        updateRelay(movedFrom: before?.workspaceID)
    }

    /// Runs the relay connection exactly while Remote management and Allow from anywhere are on and this Mac is in an
    /// account; reconnects when the Mac moves to another account, so the relay checks the new claim.
    private func updateRelay(movedFrom previousWorkspace: String?) {
        let membership = snapshot?.membership
        guard isEnabled, allowFromAnywhere, membership != nil, let state, let handler, let identity else {
            stopRelay()
            return
        }
        if let relay {
            if previousWorkspace != nil, previousWorkspace != membership?.workspaceID {
                Task { await relay.reconnectNow() }
            }
            return
        }
        let relay = RelayClient(state: state, handler: handler, identity: identity,
                                makeSocket: URLSessionRelaySocket.factory) { [weak self] status in
            let controller = self
            Task { @MainActor in controller?.relayStatus = status }
        }
        self.relay = relay
        Task { await relay.start() }
    }

    private func stopRelay() {
        guard let relay else { return }
        self.relay = nil
        relayStatus = .off
        Task { await relay.stop() }
    }

    static var deviceName: String { Host.current().localizedName ?? "Mac" }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
    }
}
#endif
