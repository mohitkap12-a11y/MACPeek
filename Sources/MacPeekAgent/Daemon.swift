#if os(macOS)
import Foundation
import CleanPeekKit
import VitalsKit
import AgentServiceKit
import RemoteAgent
import RemoteCrypto
import RemoteProtocol
import BatchKit

/// `macpeek-agent run`: the agent itself, as launchd runs it. The same pieces MacPeek's RemoteManagementController puts
/// together, minus the UI: the identity, the account membership, the local-network listener, the relay while "Allow from
/// anywhere" is on, and the agent's own history and alerts. Settings changed with `macpeek-agent set` are picked up
/// within a few seconds; account changes (`login`, `logout`) restart the daemon.
final class Daemon: @unchecked Sendable {
    private let paths: AgentPaths
    private let queue = DispatchQueue(label: "app.macpeek.agent.daemon")
    private var config = AgentConfig()
    private var configStamp: Date?
    private var name = "Mac"
    private var state: AgentState?
    private var identity: DeviceIdentity?
    private var handler: RequestHandler?
    private var listener: BonjourListener?
    private var relay: RelayClient?
    private var network: NetworkWatcher?
    /// Tells the relay before the Mac sleeps, for MacPeek Remote's offline watch.
    private var sleepWatcher: SystemSleepWatcher?
    private var vitals: HeadlessVitals?
    private var listenerStatus: BonjourListener.Status = .stopped
    /// Whether `listener` was started (`updateListener`).
    private var listening = false
    private var relayStatus: RelayClient.Status = .off
    private var snapshot: AgentState.Snapshot?
    private var lastError: String?
    private var timers: [DispatchSourceTimer] = []
    private var signals: [DispatchSourceSignal] = []
    private let startedAt = Date()

    init(paths: AgentPaths) { self.paths = paths }

    func run() async -> Int32 {
        log("macpeek-agent \(AgentBuild.version) starting as \(NSUserName()) (pid \(getpid()))")
        do {
            config = try AgentConfig.load(from: paths.configFile)
        } catch {
            log("agent.json is not valid (\(error)); using defaults until it is fixed")
        }
        configStamp = modified(paths.configFile)
        name = config.name ?? Shell.computerName
        let store = FileAgentStore(directory: paths.data)
        let loaded: FileIdentityStore.Loaded
        do {
            loaded = try FileIdentityStore(url: paths.identityFile).loadOrCreate(name: name) {
                // A disk image or restore copied another Mac's key and account: drop the account first.
                try store.saveMembership(nil)
            }
        } catch {
            log("cannot load or create the identity key in \(paths.dataDirectory): \(error)")
            return 74
        }
        if loaded.replacedCopiedIdentity {
            log("this Mac carried another Mac's identity (cloned image or restore); made its own. Run: sudo macpeek-agent login")
        } else if loaded.created {
            log("created this Mac's identity key")
        }
        let identity = loaded.identity
        self.identity = identity
        log("identity \(identity.publicIdentity.fingerprint)")

        let state = AgentState(identity: identity, store: store, settings: config.remoteSettings)
        self.state = state
        let incidents = IncidentRecorder(sources: .system(), folder: paths.incidentsFolder, includesReports: config.crashReports)
        let vitals = HeadlessVitals(readers: Self.vitalsReaders(), historyFile: paths.historyFile, alertsFile: paths.alertsFile,
                                    history: config.history, alerts: config.alerts, incidents: incidents,
                                    recordIncidents: config.incidents, includesReports: config.crashReports)
        self.vitals = vitals
        await vitals.start()

        var readers = AgentReaders.system()
        readers.vitalsHistory = { since, count in
            do { return try await vitals.points(since: since, maximumCount: count) }
            catch HeadlessVitalsError.off(let message) { throw RemoteError(.unavailable, message) }
        }
        readers.alerts = {
            do { return try await vitals.recentAlerts() }
            catch HeadlessVitalsError.off(let message) { throw RemoteError(.unavailable, message) }
        }
        readers.incidents = incidents
        readers.historyAndAlerts = { [weak self] in
            guard let self else { return nil }
            return self.queue.sync { (history: self.config.history, alerts: self.config.alerts) }
        }
        // What needs administrator rights goes to the root helper, which runs only while admin installs are on.
        let admin = SocketAdminRunner(socketPath: paths.adminSocket, policyFile: paths.adminPolicyFile)
        let handler = RequestHandler(readers: readers, actions: .system(), agentVersion: "agent \(AgentBuild.version)",
                                     host: MacServices.agent,
                                     batches: BatchRunner(installer: SystemBatchInstaller(admin: admin)))
        self.handler = handler

        await state.setOnChange { [weak self] in self?.queue.async { self?.changed() } }
        let listener = BonjourListener(state: state, handler: handler, name: name) { [weak self] status in
            self?.queue.async {
                self?.listenerStatus = status
                if case .failed(let reason) = status { self?.lastError = "listener: \(reason)"; self?.log("listener failed: \(reason)") }
                self?.writeStatus()
            }
        }
        // Started once the Mac is in an account (`updateListener`): a logged-out agent stays off the network, so it never
        // takes the Mac's Bonjour name from MacPeek.app's own Remote management.
        self.listener = listener
        let network = NetworkWatcher { [weak self] summary in
            self?.queue.async { self?.networkChanged(summary) }
        }
        self.network = network
        network.start()
        let sleepWatcher = SystemSleepWatcher { [weak self] in
            let relay: RelayClient? = self?.queue.sync { self?.relay }
            await relay?.willSleep()
        }
        self.sleepWatcher = sleepWatcher
        sleepWatcher.start()

        queue.async { self.changed() }
        every(15) { [weak self] in self?.writeStatus() }
        every(5) { [weak self] in self?.reloadConfigIfChanged() }
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler { [weak self] in self?.shutdown() }
            source.resume()
            signals.append(source)
        }
        log("running as \(name)")
        // Runs until a signal ends the process.
        while true { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }
    }

    // MARK: Changes (on `queue`)

    private func changed() {
        guard let state else { return }
        Task {
            let snapshot = await state.snapshot()
            self.queue.async {
                let before = self.snapshot?.membership?.workspaceID
                self.snapshot = snapshot
                self.updateListener()
                self.updateRelay(movedFrom: before)
                self.writeStatus()
            }
        }
    }

    /// Listens on the local network only while the Mac is in an account. Out of one, no console can use it, and its
    /// Bonjour name would push MacPeek.app's listener (if that is on) to "Name (2)", where consoles never look.
    private func updateListener() {
        guard let listener else { return }
        let inAccount = snapshot?.membership != nil
        if inAccount, !listening {
            listening = true
            listener.start()
            log("in an account: listening on the local network")
        } else if !inAccount, listening {
            listening = false
            listener.stop()
            log("not in an account: stopped listening on the local network (sudo macpeek-agent login)")
        }
    }

    private func updateRelay(movedFrom previous: String?) {
        let membership = snapshot?.membership
        guard config.allowFromAnywhere, membership != nil, let state, let handler, let identity else {
            if let relay {
                self.relay = nil
                relayStatus = .off
                Task { await relay.stop() }
                log("relay off")
            }
            return
        }
        if let relay {
            if previous != nil, previous != membership?.workspaceID { Task { await relay.reconnectNow() } }
            return
        }
        let relay = RelayClient(state: state, handler: handler, identity: identity, makeSocket: URLSessionRelaySocket.factory) { [weak self] status in
            self?.queue.async {
                guard let self else { return }
                if status != self.relayStatus { self.log("relay: \(Self.describe(status))") }
                self.relayStatus = status
                self.writeStatus()
            }
        }
        self.relay = relay
        Task { await relay.start() }
    }

    private func networkChanged(_ summary: String) {
        log("network changed: \(summary)")
        listener?.restartIfFailed()
        if let relay { Task { await relay.reconnectNow() } }
    }

    private func reloadConfigIfChanged() {
        let stamp = modified(paths.configFile)
        guard stamp != configStamp else { return }
        configStamp = stamp
        guard let fresh = try? AgentConfig.load(from: paths.configFile) else {
            log("agent.json changed but is not valid; keeping the current settings")
            return
        }
        let old = config
        config = fresh
        if fresh.name != old.name { log("the name changes after a restart: sudo macpeek-agent restart") }
        log("settings changed: " + fresh.describe(role: nil).filter { $0.0 != "role" }.map { "\($0.0)=\($0.1)" }.joined(separator: " "))
        let settings = fresh.remoteSettings
        let handler = self.handler
        Task {
            await self.state?.update(settings)
            // Runbooks stop at once when they, or actions, are turned off.
            if !settings.runbooksEffective { await handler?.stopRunbooks(reason: "Runbooks were turned off on this Mac.") }
            await self.vitals?.configure(history: fresh.history, alerts: fresh.alerts, incidents: fresh.incidents,
                                         includesReports: fresh.crashReports)
            self.queue.async { self.changed() }
        }
    }

    private func shutdown() {
        log("stopping")
        listener?.stop()
        network?.stop()
        sleepWatcher?.stop()
        let relay = relay, state = state, vitals = vitals
        let handler = handler
        Task {
            await handler?.stopRunbooks(reason: "The agent on this Mac is stopping.")
            await relay?.stop()
            await state?.closeAll(reason: "The agent on this Mac is stopping.")
            await vitals?.stop()
            self.queue.async {
                self.listenerStatus = .stopped
                self.relayStatus = .off
                self.writeStatus(stopping: true)
                exit(0)
            }
        }
        queue.asyncAfter(deadline: .now() + 5) { exit(0) }
    }

    // MARK: Status

    private func writeStatus(stopping: Bool = false) {
        guard let identity else { return }
        var listener: String
        var port: Int?
        switch listenerStatus {
        case .listening(let p): listener = "listening"; port = Int(p)
        case .starting: listener = "starting"
        case .stopped: listener = snapshot?.membership == nil ? "idle: not in an account" : "stopped"
        case .failed(let reason): listener = "failed: \(reason)"
        }
        if stopping { listener = "stopped" }
        let membership = snapshot?.membership
        let status = AgentStatus(version: AgentBuild.version, pid: getpid(), startedAt: startedAt,
                                 updatedAt: stopping ? .distantPast : Date(), name: name,
                                 fingerprint: identity.publicIdentity.fingerprint, listener: listener, port: port,
                                 relay: config.allowFromAnywhere ? Self.describe(relayStatus) : "off (macpeek-agent set anywhere on)",
                                 account: membership?.name, workspaceID: membership?.workspaceID,
                                 connectedConsoles: snapshot?.connectedConsoles.count ?? 0, openTunnels: snapshot?.tunnels.count ?? 0,
                                 lastError: lastError)
        do { try status.save(to: paths.statusFile) } catch { log("cannot write status.json: \(error)") }
    }

    static func describe(_ status: RelayClient.Status) -> String {
        switch status {
        case .off: return "off"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .notInAccount: return "not in an account"
        case .waiting(let retryAt, let reason):
            return "\(reason) (retrying in \(max(1, Int(retryAt.timeIntervalSinceNow)))s)"
        }
    }

    // MARK: Helpers

    private func every(_ seconds: Int, _ work: @escaping () -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(seconds), repeating: .seconds(seconds))
        timer.setEventHandler(handler: work)
        timer.resume()
        timers.append(timer)
    }

    private func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static let stamp: ISO8601DateFormatter = ISO8601DateFormatter()

    private func log(_ line: String) {
        print("\(Self.stamp.string(from: Date())) \(line)")
    }

    private static func vitalsReaders() -> HeadlessVitals.Readers {
        let readers = AgentReaders.system()
        var vitals = HeadlessVitals.Readers(cpu: readers.cpuSnapshot, memory: readers.memory, counters: readers.networkCounters,
                                            processes: readers.processUsage, sensors: { try? readers.sensors() })
        let disk = StartupDiskReading()
        vitals.disk = { disk.read().map { DiskObservation(name: $0.name, availableBytes: $0.availableBytes, reclaimableBytes: $0.reclaimableBytes) } }
        return vitals
    }
}
#endif
