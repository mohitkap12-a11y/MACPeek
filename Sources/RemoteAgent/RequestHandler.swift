import Foundation
import MacPeekCore
import CPUPeekKit
import MemoryPeekKit
import DiskPeekKit
import NetPeekKit
import PortPeekKit
import ProcessPeekKit
import SleepPeekKit
import DNSPeekKit
import USBPeekKit
import ContainerPeekKit
import GPUPeekKit
import ModelPeekKit
import RemoteProtocol
import VitalsKit
import SensorsKit
import BatchKit
import UpdatePeekKit
import CleanPeekKit
import RunbookKit

/// Where the agent's answers come from. `system()` uses the same readers as MacPeek's own utilities; tests pass fakes.
public struct AgentReaders: Sendable {
    public var device: @Sendable () -> DeviceInfo
    public var cpuTopology: @Sendable () -> CPUTopology
    public var cpuSnapshot: @Sendable () throws -> CPUSnapshot
    public var memory: @Sendable () throws -> MemoryStats
    public var processUsage: @Sendable () throws -> ProcessUsageSnapshot
    public var volumes: @Sendable () throws -> [VolumeCapacity]
    public var networkCounters: @Sendable () throws -> [InterfaceCounters]
    public var networkSnapshot: @Sendable () async throws -> NetSnapshot
    public var ports: @Sendable () async throws -> [PortInfo]
    public var processes: @Sendable () async throws -> ProcessSnapshot
    public var sleep: @Sendable () async throws -> SleepSnapshot
    public var dnsConfiguration: @Sendable () async throws -> DNSConfiguration
    public var dnsProbe: @Sendable (_ server: String, _ name: String) async throws -> ServerProbe
    public var networkExtras: @Sendable () async throws -> NetExtras
    public var dnsOverrides: @Sendable () async throws -> DNSOverrides
    public var bluetooth: @Sendable () async throws -> BluetoothReport
    public var processOrigin: @Sendable (_ process: ProcessEntry, _ snapshot: ProcessSnapshot) async throws -> ProcessOrigin
    public var openFiles: @Sendable (_ process: ProcessEntry) async throws -> OpenFilesReport
    public var containers: @Sendable () async throws -> ContainerSnapshot
    public var images: @Sendable () async throws -> ImageSnapshot
    public var gpu: @Sendable () async throws -> GPUSnapshot
    public var models: @Sendable () async throws -> ModelSnapshot
    public var modelLibrary: @Sendable () async throws -> ModelLibrarySnapshot
    public var volumeIO: @Sendable () throws -> [VolumeIOCounters]
    /// Temperatures, fans and power.
    public var sensors: @Sendable () throws -> SensorSnapshot = { SystemSensorShared.reader.read() }
    /// The app's 24-hour history (`VitalsMonitor`); unavailable unless the app provides it.
    public var vitalsHistory: @Sendable (_ since: Date, _ maximumCount: Int) async throws -> [VitalsPoint] = { _, _ in
        throw RemoteError(.unavailable, "This Mac does not keep history.")
    }
    /// The alerts the app raised; unavailable unless the app provides them.
    public var alerts: @Sendable () async throws -> [AlertEvent] = { throw RemoteError(.unavailable, "This Mac does not raise alerts.") }
    /// Whether history and alerts are on, for `Capabilities.services`. Nil: this host has no such switches.
    public var historyAndAlerts: @Sendable () async -> (history: Bool, alerts: Bool)? = { nil }
    /// What went wrong on this Mac (`IncidentRecorder`). Nil: this host records none.
    public var incidents: IncidentRecorder?
    /// Whether macOS Remote Login (sshd) is on. Nil when it cannot be read.
    public var remoteLogin: @Sendable () -> Bool? = { RemoteLogin.isOn() }
    /// What is out of date (UpdatePeek): answers at once, checking in the background. `refresh` asks for a new check.
    public var updates: @Sendable (_ refresh: Bool) async throws -> UpdatesSnapshot = { _ in
        throw RemoteError(.unavailable, "This Mac does not report that.")
    }
    /// What can be removed (CleanPeek): answers at once, scanning in the background. `refresh` asks for a new scan.
    public var cleanReport: @Sendable (_ refresh: Bool) async throws -> CleanReport = { _ in
        throw RemoteError(.unavailable, "This Mac does not report that.")
    }
    public var cleanHistory: @Sendable () async throws -> [CleanRun] = { throw RemoteError(.unavailable, "This Mac does not report that.") }

    public init(device: @escaping @Sendable () -> DeviceInfo, cpuTopology: @escaping @Sendable () -> CPUTopology,
                cpuSnapshot: @escaping @Sendable () throws -> CPUSnapshot, memory: @escaping @Sendable () throws -> MemoryStats,
                processUsage: @escaping @Sendable () throws -> ProcessUsageSnapshot,
                volumes: @escaping @Sendable () throws -> [VolumeCapacity],
                networkCounters: @escaping @Sendable () throws -> [InterfaceCounters],
                networkSnapshot: @escaping @Sendable () async throws -> NetSnapshot,
                ports: @escaping @Sendable () async throws -> [PortInfo],
                processes: @escaping @Sendable () async throws -> ProcessSnapshot,
                sleep: @escaping @Sendable () async throws -> SleepSnapshot,
                dnsConfiguration: @escaping @Sendable () async throws -> DNSConfiguration = {
                    throw RemoteError(.unavailable, "DNS is not available here.")
                },
                dnsProbe: @escaping @Sendable (String, String) async throws -> ServerProbe = { _, _ in
                    throw RemoteError(.unavailable, "DNS is not available here.")
                },
                networkExtras: @escaping @Sendable () async throws -> NetExtras = { throw RemoteError(.unavailable, "This Mac does not report that.") },
                dnsOverrides: @escaping @Sendable () async throws -> DNSOverrides = { throw RemoteError(.unavailable, "This Mac does not report that.") },
                bluetooth: @escaping @Sendable () async throws -> BluetoothReport = { throw RemoteError(.unavailable, "This Mac does not report that.") },
                processOrigin: @escaping @Sendable (ProcessEntry, ProcessSnapshot) async throws -> ProcessOrigin = { _, _ in
                    throw RemoteError(.unavailable, "This Mac does not report that.")
                },
                openFiles: @escaping @Sendable (ProcessEntry) async throws -> OpenFilesReport = { _ in
                    throw RemoteError(.unavailable, "This Mac does not report that.")
                },
                containers: @escaping @Sendable () async throws -> ContainerSnapshot = { throw RemoteError(.unavailable, "This Mac does not report that.") },
                images: @escaping @Sendable () async throws -> ImageSnapshot = { throw RemoteError(.unavailable, "This Mac does not report that.") },
                gpu: @escaping @Sendable () async throws -> GPUSnapshot = { throw RemoteError(.unavailable, "This Mac does not report that.") },
                models: @escaping @Sendable () async throws -> ModelSnapshot = { throw RemoteError(.unavailable, "This Mac does not report that.") },
                modelLibrary: @escaping @Sendable () async throws -> ModelLibrarySnapshot = { throw RemoteError(.unavailable, "This Mac does not report that.") },
                volumeIO: @escaping @Sendable () throws -> [VolumeIOCounters] = { throw RemoteError(.unavailable, "This Mac does not report that.") }) {
        self.device = device
        self.cpuTopology = cpuTopology
        self.cpuSnapshot = cpuSnapshot
        self.memory = memory
        self.processUsage = processUsage
        self.volumes = volumes
        self.networkCounters = networkCounters
        self.networkSnapshot = networkSnapshot
        self.ports = ports
        self.processes = processes
        self.sleep = sleep
        self.dnsConfiguration = dnsConfiguration
        self.dnsProbe = dnsProbe
        self.networkExtras = networkExtras
        self.dnsOverrides = dnsOverrides
        self.bluetooth = bluetooth
        self.processOrigin = processOrigin
        self.openFiles = openFiles
        self.containers = containers
        self.images = images
        self.gpu = gpu
        self.models = models
        self.modelLibrary = modelLibrary
        self.volumeIO = volumeIO
    }

    public static func system() -> AgentReaders {
        let cpu = SystemCPUReader(), memory = SystemMemoryReader(), usage = SystemProcessUsageReader()
        let volumes = SystemVolumeCapacityReader(), volumeIO = SystemVolumeIOReader(), counters = SystemInterfaceCountersReader(), network = SystemNetworkReader()
        let ports = PortService(), processes = PSProcessLister(), sleep = PMSetSleepReader(), device = SystemDeviceInfoReader()
        let dns = SystemDNSReader()
        let overrides = FileDNSOverridesReader(), bluetooth = SystemBluetoothReader(), insight = SystemProcessInsightReader()
        let containers = IntervalSampler<ProcessUsageSnapshot?, ContainerSnapshot>(initial: nil) { previous, interval in
            try await SystemContainerReader(usage: usage).snapshot(previous: previous, interval: interval)
        }
        let gpu = IntervalSampler<[GPUClient]?, GPUSnapshot>(initial: nil) { previous, interval in
            try await SystemGPUReader(power: GPUPowerShared.sampler, deviceFacts: GPUPowerShared.deviceFacts).snapshot(previousClients: previous, interval: interval)
        }
        let models = IntervalSampler<ModelSamplingState?, ModelSnapshot>(initial: nil) { previous, _ in
            let (snapshot, state) = try await SystemModelReader(usage: usage, gpu: SystemGPUReader()).snapshot(previous: previous)
            return (snapshot, state)
        }
        var readers = AgentReaders(device: { device.read() }, cpuTopology: { cpu.topology() }, cpuSnapshot: { try cpu.snapshot() },
                            memory: { try memory.read() }, processUsage: { try usage.read(isCancelled: { false }) },
                            volumes: { try volumes.read() }, networkCounters: { try counters.read() },
                            networkSnapshot: { try await network.snapshot() }, ports: { try await ports.scan() },
                            processes: { try await processes.snapshot() }, sleep: { try await sleep.snapshot() },
                            dnsConfiguration: { try await dns.configuration() },
                            dnsProbe: { server, name in try await dns.probe(server: server, name: name) },
                            networkExtras: { try await network.extras(wifiInterface: try? await network.snapshot().primary.flatMap { $0.isWiFi ? $0.name : nil }) },
                            dnsOverrides: { overrides.overrides() }, bluetooth: { try await bluetooth.bluetooth() },
                            processOrigin: { entry, snapshot in await insight.origin(of: entry, in: snapshot) },
                            openFiles: { entry in try await insight.openFiles(of: entry, limit: 300) },
                            containers: { try await containers.read() }, images: { try await SystemImageReader().snapshot() },
                            gpu: { try await gpu.read() },
                            models: { try await models.read() }, modelLibrary: { await SystemModelLibrary().library() },
                            volumeIO: { try volumeIO.read() })
        readers.updates = { refresh in await AgentReaders.updatesMonitor.snapshot(refresh: refresh) }
        readers.cleanReport = { refresh in await SharedCleanMonitor.monitor.report(refresh: refresh) }
        readers.cleanHistory = { await SharedCleanMonitor.monitor.runs }
        return readers
    }

    /// One monitor for the whole process, so every console shares one check.
    static let updatesMonitor = UpdatesMonitor(service: .system())
}

/// How the agent carries out actions. `system()` uses MacPeek's safe-termination services, which re-check the target
/// (same process, still holding the port) before any signal and never escalate to SIGKILL on their own.
public struct AgentActions: Sendable {
    public var freePort: @Sendable (PortInfo, _ force: Bool) async -> TerminationResult
    public var quitProcess: @Sendable (ProcessEntry, _ force: Bool) async -> TerminationResult
    public var containerAction: @Sendable (ContainerAction, ContainerInfo, ContainerEngineKind) async -> ContainerActionResult
    public var imageRemove: @Sendable (ImageInfo) async -> ContainerActionResult
    public var containerRun: @Sendable (ImageInfo, ContainerRunOptions) async -> ContainerRunResult
    public var modelAction: @Sendable (ModelAction, StoredModel) async -> ModelActionResult
    /// Removes items of the latest CleanPeek scan, for the named console.
    public var clean: @Sendable (CleanRequest, _ requestedBy: String) async throws -> CleanRun = { _, _ in
        throw RemoteError(.unavailable, "This Mac does not clean.")
    }

    public init(freePort: @escaping @Sendable (PortInfo, Bool) async -> TerminationResult,
                quitProcess: @escaping @Sendable (ProcessEntry, Bool) async -> TerminationResult,
                containerAction: @escaping @Sendable (ContainerAction, ContainerInfo, ContainerEngineKind) async -> ContainerActionResult = { _, _, _ in
                    .failed("This Mac does not manage containers.")
                },
                imageRemove: @escaping @Sendable (ImageInfo) async -> ContainerActionResult = { _ in
                    .failed("This Mac does not manage images.")
                },
                containerRun: @escaping @Sendable (ImageInfo, ContainerRunOptions) async -> ContainerRunResult = { _, _ in
                    .failed("This Mac does not manage containers.")
                },
                modelAction: @escaping @Sendable (ModelAction, StoredModel) async -> ModelActionResult = { _, _ in
                    .failed("This Mac does not manage models.")
                }) {
        self.freePort = freePort
        self.quitProcess = quitProcess
        self.containerAction = containerAction
        self.imageRemove = imageRemove
        self.containerRun = containerRun
        self.modelAction = modelAction
    }

    public static func system() -> AgentActions {
        let kill = KillService(discovery: LsofPortDiscovery()), terminator = ProcessTerminator()
        let containers = SystemContainerController(), images = SystemImageController(), models = SystemModelLibrary()
        var actions = AgentActions(freePort: { port, force in force ? await kill.forceTerminate(port) : await kill.terminate(port) },
                            quitProcess: { entry, force in
                                force ? await terminator.forceTerminate(entry) : await terminator.terminate(entry)
                            },
                            containerAction: { action, container, engine in
                                await containers.perform(action, on: container, engine: engine)
                            },
                            imageRemove: { image in await images.remove(image) },
                            containerRun: { image, options in await images.run(image, options: options) },
                            modelAction: { action, model in await models.perform(action, on: model) })
        actions.clean = { request, by in try await SharedCleanMonitor.monitor.clean(request, requestedBy: by) }
        return actions
    }
}

/// Answers one decrypted request from a paired console.
public struct RequestHandler: Sendable {
    /// For the activity log: what an action was and how it ended.
    public struct ActionRecord: Equatable, Sendable {
        public let event: String
        public let outcome: String
    }

    let readers: AgentReaders
    let actions: AgentActions
    let agentVersion: String
    /// `MacServices.app` or `MacServices.agent`.
    let host: String
    /// Connects tunnels to this Mac's 127.0.0.1 (`tunnel.open`, answered by `AgentConnection`).
    let tunnelDialer: TunnelDialing
    /// Installs batches (`batch.*`), one at a time, shared by every console.
    let batches: BatchRunner
    /// Runs runbooks (`runbook.*`), one at a time, shared by every console.
    public let runbooks: RunbookRunner

    public init(readers: AgentReaders, actions: AgentActions, agentVersion: String, host: String = MacServices.app,
                tunnelDialer: TunnelDialing = RequestHandler.systemTunnelDialer, batches: BatchRunner = BatchRunner(),
                runbooks: RunbookRunner = RunbookRunner()) {
        self.runbooks = runbooks
        self.readers = readers
        self.actions = actions
        self.agentVersion = agentVersion
        self.host = host
        self.tunnelDialer = tunnelDialer
        self.batches = batches
    }

    /// Network.framework on macOS; none where it is missing.
    public static var systemTunnelDialer: TunnelDialing {
        #if canImport(Network)
        return LoopbackTunnelDialer()
        #else
        return UnavailableTunnelDialer()
        #endif
    }

    /// `log` writes to the activity log later, for what finishes after the answer (each item of a batch).
    public func handle(_ request: Envelope, from console: PairedConsole, settings: RemoteSettings,
                       log: @escaping BatchRunner.Log = { _, _ in }) async
        -> (response: Envelope, record: ActionRecord?) {
        guard request.version == RemoteProtocolVersion.current else {
            return (request.failure(RemoteError(.unsupportedVersion, "This Mac speaks protocol version \(RemoteProtocolVersion.current).")), nil)
        }
        guard request.kind == .request else {
            return (request.failure(RemoteError(.invalidPayload, "Only requests are accepted.")), nil)
        }
        if request.operation.isAction {
            return await act(request, console: console, settings: settings, log: log)
        }
        do {
            return (try await read(request, console: console, settings: settings), nil)
        } catch let error as RemoteError {
            return (request.failure(error), nil)
        } catch {
            return (request.failure(RemoteError(.unavailable, error.localizedDescription)), nil)
        }
    }

    /// The Mac's own switches. `settings.tunnels` may already be narrowed to this connection's route; the Mac's
    /// setting is what the person chose, so the Services list shows that.
    private func services(_ settings: RemoteSettings) async -> MacServices {
        let extras = await readers.historyAndAlerts()
        return MacServices(host: host, allowActions: settings.allowActions, allowInstalls: settings.allowInstalls,
                           allowFromAnywhere: settings.allowFromAnywhere, tunnels: settings.tunnels,
                           remoteLogin: readers.remoteLogin(), history: extras?.history, alerts: extras?.alerts,
                           allowAdminInstalls: settings.allowAdminInstalls, allowRunbooks: settings.allowRunbooks,
                           incidents: await readers.incidents?.isOn)
    }

    private func incidentRecorder() async throws -> IncidentRecorder {
        guard let recorder = readers.incidents else { throw RemoteError(.unavailable, "This Mac does not record incidents.") }
        guard await recorder.isOn else { throw RemoteError(.unavailable, "Incidents are turned off on this Mac.") }
        return recorder
    }

    private func read(_ request: Envelope, console: PairedConsole, settings: RemoteSettings) async throws -> Envelope {
        switch request.operation {
        case .capabilities:
            // `settings.tunnels` is already what this connection's route allows (AgentConnection); a viewer gets none.
            return try request.response(Capabilities(protocolVersion: RemoteProtocolVersion.features, agentVersion: agentVersion,
                                                     device: readers.device(),
                                                     operations: Operation.reads + Operation.actions + Operation.workspace + Operation.tunnels,
                                                     actionsAllowed: settings.allowActions && console.role.mayAct,
                                                     tunnels: console.role.mayAct ? settings.tunnels : .off,
                                                     installsAllowed: settings.allowActions && settings.allowInstalls && console.role.mayAct,
                                                     features: RemoteFeature.all,
                                                     services: await services(settings),
                                                     adminInstallsAllowed: settings.adminInstallsEffective && console.role.mayAct,
                                                     runbooksAllowed: settings.runbooksEffective && console.role.mayAct))
        case .deviceInfo: return try request.response(readers.device())
        case .cpuTopology: return try request.response(readers.cpuTopology())
        case .cpuSnapshot: return try request.response(try readers.cpuSnapshot())
        case .memoryStats: return try request.response(try readers.memory())
        case .processUsage: return try request.response(try readers.processUsage())
        case .diskVolumes: return try request.response(try readers.volumes())
        case .diskIO: return try request.response(try readers.volumeIO())
        case .networkCounters: return try request.response(try readers.networkCounters())
        case .networkSnapshot: return try request.response(try await readers.networkSnapshot())
        case .ports: return try request.response(try await readers.ports())
        case .processes: return try request.response(try await readers.processes())
        case .sleep: return try request.response(try await readers.sleep())
        case .dnsConfiguration: return try request.response(try await readers.dnsConfiguration())
        case .dnsProbe:
            let body = try request.body(DNSProbeRequest.self)
            guard NetworkInput.isHostname(body.name) else { throw RemoteError(.invalidPayload, "That is not a host name.") }
            let configuration = try await readers.dnsConfiguration()
            let servers = Set((configuration.resolvers + configuration.scopedResolvers).flatMap(\.nameservers))
            guard servers.contains(body.server) else {
                throw RemoteError(.notPermitted, "This Mac only tests the DNS servers it is configured to use.")
            }
            return try request.response(try await readers.dnsProbe(body.server, body.name))
        case .networkExtras: return try request.response(try await readers.networkExtras())
        case .dnsOverrides: return try request.response(try await readers.dnsOverrides())
        case .bluetooth: return try request.response(try await readers.bluetooth())
        case .containers: return try request.response(try await readers.containers())
        case .images: return try request.response(try await readers.images())
        case .gpu: return try request.response(try await readers.gpu())
        case .models: return try request.response(try await readers.models())
        case .modelLibrary: return try request.response(try await readers.modelLibrary())
        case .sensors: return try request.response(try readers.sensors())
        case .vitalsHistory:
            let body = try request.body(VitalsHistoryRequest.self)
            let count = min(max(body.maximumCount, 1), 1_440)
            return try request.response(try await readers.vitalsHistory(body.since, count))
        case .alerts:
            // A console that names no generation is older than the low-disk alert: leave out kinds it can't decode.
            let generation = (try? request.body(AlertsRequest.self))?.generation ?? 1
            return try request.response(try await readers.alerts().filter { $0.kind.generation <= generation })
        case .incidents:
            let since = try request.body(IncidentsRequest.self).since
            return try request.response(try await incidentRecorder().incidents(since: since))
        case .incident:
            guard let incident = try await incidentRecorder().incident(request.body(IncidentRequest.self).id) else {
                throw RemoteError(.unavailable, "This incident is no longer on the Mac.")
            }
            return try request.response(incident)
        case .incidentReport:
            guard let text = try await incidentRecorder().reportText(request.body(IncidentRequest.self).id) else {
                throw RemoteError(.unavailable, "macOS has removed this report, or reports are turned off on this Mac.")
            }
            return try request.response(IncidentReportText(text: text))
        case .cleanReport:
            let body = (try? request.body(CleanReportRequest.self)) ?? CleanReportRequest()
            return try request.response(try await readers.cleanReport(body.refresh))
        case .cleanHistory: return try request.response(try await readers.cleanHistory())
        case .updates:
            let body = (try? request.body(UpdatesRequest.self)) ?? UpdatesRequest()
            return try request.response(try await readers.updates(body.refresh))
        case .batchPreflight:
            let plan = try request.body(BatchPlan.self)
            if let problem = BatchValidation.problem(with: plan) { throw RemoteError(.invalidPayload, problem) }
            return try request.response(await batches.check(plan))
        case .batchStatus:
            let body = try request.body(BatchStatusRequest.self)
            return try request.response(await batches.status(id: body.id))
        case .runbookStatus:
            let body = try request.body(RunbookStatusRequest.self)
            return try request.response(await runbooks.status(id: body.id, includeOutput: body.includeOutput && body.id != nil))
        case .processOrigin, .processOpenFiles:
            let body = try request.body(ProcessRequest.self)
            // Answer only about the process the console saw: the PID must still belong to it (same start time).
            let snapshot = try await readers.processes()
            guard let current = snapshot.entry(pid: body.process.pid),
                  PSProcessLister.sameProcess(current.startTime, body.process.startTime) else {
                throw RemoteError(.unavailable, "That process has exited, or its PID now belongs to a different process.")
            }
            if request.operation == .processOpenFiles { return try request.response(try await readers.openFiles(current)) }
            let origin = try await readers.processOrigin(current, snapshot)
            let advice = KillAdvice.assess(entry: current, snapshot: snapshot, origin: origin, currentUID: Int(getuid()))
            return try request.response(ProcessOriginReport(origin: origin, advice: advice))
        default:
            throw RemoteError(.unknownOperation, "This Mac does not know \(request.operation.rawValue).")
        }
    }

    private func act(_ request: Envelope, console: PairedConsole, settings: RemoteSettings,
                     log: @escaping BatchRunner.Log) async -> (response: Envelope, record: ActionRecord?) {
        let event: String
        do {
            switch request.operation {
            case .freePort:
                let body = try request.body(FreePortRequest.self)
                event = "\(body.force ? "Force-free" : "Free") port \(body.port.port) (\(body.port.processName), PID \(body.port.pid))"
                if let refusal = refusal(console: console, settings: settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                let result = await actions.freePort(body.port, body.force)
                return (try request.response(ActionResult(result: result)), ActionRecord(event: event, outcome: Self.outcome(result)))
            case .quitProcess:
                let body = try request.body(QuitProcessRequest.self)
                event = "\(body.force ? "Force quit" : "Quit") \(body.process.name) (PID \(body.process.pid))"
                if let refusal = refusal(console: console, settings: settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                let result = await actions.quitProcess(body.process, body.force)
                return (try request.response(ActionResult(result: result)), ActionRecord(event: event, outcome: Self.outcome(result)))
            case .containerAction:
                let body = try request.body(ContainerActionRequest.self)
                event = "\(body.action.title) container \(body.container.name) (\(body.engine.displayName))"
                if let refusal = refusal(console: console, settings: settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                guard ContainerID.isValid(body.container.id) else {
                    return (request.failure(RemoteError(.invalidPayload, "That is not a container ID.")),
                            ActionRecord(event: event, outcome: "Refused: not a container ID"))
                }
                let result = await actions.containerAction(body.action, body.container, body.engine)
                let outcome: String
                switch result {
                case .done: outcome = "Done"
                case .changed(let reason): outcome = "Refused: \(reason)"
                case .failed(let reason): outcome = "Failed: \(reason)"
                }
                return (try request.response(ContainerActionResponse(result: result)), ActionRecord(event: event, outcome: outcome))
            case .imageRemove:
                let body = try request.body(ImageRemoveRequest.self)
                event = "Delete image \(body.image.displayName)"
                if let refusal = refusal(console: console, settings: settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                guard SystemImageController.problem(with: body.image) == nil else {
                    return (request.failure(RemoteError(.invalidPayload, "That is not an image.")),
                            ActionRecord(event: event, outcome: "Refused: not an image"))
                }
                let result = await actions.imageRemove(body.image)
                return (try request.response(ImageRemoveResponse(result: result)), ActionRecord(event: event, outcome: Self.outcome(result)))
            case .containerRun:
                let body = try request.body(ContainerRunRequest.self)
                event = "Run container from \(body.image.displayName)"
                if let refusal = refusal(console: console, settings: settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                if let problem = SystemImageController.problem(with: body.image) ?? ImageReference.problem(with: body.options) {
                    return (request.failure(RemoteError(.invalidPayload, problem)), ActionRecord(event: event, outcome: "Refused: \(problem)"))
                }
                let result = await actions.containerRun(body.image, body.options)
                let outcome: String
                switch result {
                case .started: outcome = "Done"
                case .changed(let reason): outcome = "Refused: \(reason)"
                case .failed(let reason): outcome = "Failed: \(reason)"
                }
                return (try request.response(ContainerRunResponse(result: result)), ActionRecord(event: event, outcome: outcome))
            case .modelAction:
                let body = try request.body(ModelActionRequest.self)
                event = "\(body.action.title) \(body.model.runner.displayName) model \(body.model.name)"
                if let refusal = refusal(console: console, settings: settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                if let problem = ModelManagement.problem(with: body.model) {
                    return (request.failure(RemoteError(.invalidPayload, problem)), ActionRecord(event: event, outcome: "Refused: \(problem)"))
                }
                let result = await actions.modelAction(body.action, body.model)
                let outcome: String
                switch result {
                case .done: outcome = "Done"
                case .changed(let reason): outcome = "Refused: \(reason)"
                case .failed(let reason): outcome = "Failed: \(reason)"
                }
                return (try request.response(ModelActionResponse(result: result)), ActionRecord(event: event, outcome: outcome))
            case .cleanRun:
                let body = try request.body(CleanRequest.self)
                event = "Clean \(body.itemIDs.count) \(body.itemIDs.count == 1 ? "item" : "items") (CleanPeek)"
                if let refusal = refusal(console: console, settings: settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                do {
                    let run = try await actions.clean(body, console.identity.name)
                    return (try request.response(CleanRunResponse(run: run)), ActionRecord(event: event, outcome: run.summary))
                } catch let error as CleanError {
                    return (request.failure(RemoteError(.unavailable, error.message)), ActionRecord(event: event, outcome: "Refused: \(error.message)"))
                }
            case .batchStart:
                let plan = try request.body(BatchPlan.self)
                event = "Start batch “\(plan.name)” (\(plan.items.count) \(plan.items.count == 1 ? "item" : "items"))"
                if let refusal = refusal(console: console, settings: settings) ?? installRefusal(settings)
                    ?? adminRefusal(plan, settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                if let problem = BatchValidation.problem(with: plan) {
                    return (request.failure(RemoteError(.invalidPayload, problem)), ActionRecord(event: event, outcome: "Refused: \(problem)"))
                }
                // Logged before the batch starts, so the log never shows an item before its batch.
                await log(event, "Started")
                let status = await batches.start(plan, by: console.identity.name, log: log)
                return (try request.response(status), nil)
            case .batchCancel:
                let body = try request.body(BatchStatusRequest.self)
                guard let id = body.id else { throw RemoteError(.invalidPayload, "Say which batch to stop.") }
                let known = await batches.status(id: id).first
                event = "Stop batch “\(known?.name ?? id)”"
                if let refusal = refusal(console: console, settings: settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                guard let status = await batches.cancel(id: id) else {
                    return (request.failure(RemoteError(.unavailable, "This Mac has no batch with that id.")), nil)
                }
                return (try request.response([status]), ActionRecord(event: event, outcome: "Done"))
            case .runbookStart:
                let body = try request.body(RunbookRequest.self)
                event = RunbookRunner.event(for: RunbookStatus(request: body, startedBy: console.identity.name, createdAt: Date()))
                if let refusal = refusal(console: console, settings: settings) ?? runbookRefusal(settings) {
                    return (request.failure(refusal), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
                if let problem = RunbookValidation.problem(with: body) {
                    return (request.failure(RemoteError(.invalidPayload, problem)), ActionRecord(event: event, outcome: "Refused: \(problem)"))
                }
                switch await runbooks.start(body, by: console.identity.name, log: log) {
                case .success(let status):
                    return (try request.response(status), nil)
                case .failure(let refusal):
                    return (request.failure(RemoteError(.unavailable, refusal.message)), ActionRecord(event: event, outcome: "Refused: \(refusal.message)"))
                }
            case .runbookCancel:
                let body = try request.body(RunbookStatusRequest.self)
                guard let id = body.id else { throw RemoteError(.invalidPayload, "Say which runbook to stop.") }
                let known = await runbooks.status(id: id).first
                event = "Stop runbook “\(known?.name ?? id)”"
                // Stopping needs only View and act: a run should always be stoppable, even after runbooks were turned off.
                guard console.role.mayAct else {
                    let error = RemoteError(.notPermitted, "This device has view-only access to this Mac.")
                    return (request.failure(error), ActionRecord(event: event, outcome: "Refused: \(error.message)"))
                }
                guard let status = await runbooks.cancel(id: id, reason: "Stopped from \(console.identity.name).") else {
                    return (request.failure(RemoteError(.unavailable, "This Mac has no runbook run with that id.")), nil)
                }
                return (try request.response([status]), ActionRecord(event: event, outcome: "Done"))
            default:
                return (request.failure(RemoteError(.unknownOperation, "This Mac does not know \(request.operation.rawValue).")), nil)
            }
        } catch let error as RemoteError {
            return (request.failure(error), nil)
        } catch {
            return (request.failure(RemoteError(.invalidPayload, error.localizedDescription)), nil)
        }
    }

    private func refusal(console: PairedConsole, settings: RemoteSettings) -> RemoteError? {
        guard console.role.mayAct else { return RemoteError(.notPermitted, "This device has view-only access to this Mac.") }
        guard settings.allowActions else { return RemoteError(.actionsDisabled, "Actions are turned off on this Mac.") }
        return nil
    }

    /// Runbooks need "Allow runbooks" on top of "Allow actions". Older consoles know only `actionsDisabled`.
    private func runbookRefusal(_ settings: RemoteSettings) -> RemoteError? {
        settings.allowRunbooks ? nil : RemoteError(.actionsDisabled, "Runbooks are turned off on this Mac.")
    }

    /// Stops every runbook waiting or running, when "Allow runbooks", actions or Remote management are turned off.
    public func stopRunbooks(reason: String) async {
        await runbooks.cancelAll(reason: reason)
    }

    /// Installing needs "Allow installs" on top of "Allow actions". Older consoles know only `actionsDisabled`.
    private func installRefusal(_ settings: RemoteSettings) -> RemoteError? {
        settings.allowInstalls ? nil : RemoteError(.actionsDisabled, "Installs are turned off on this Mac.")
    }

    /// macOS updates always need administrator rights: only with admin installs on (`macpeek-agent`, or MacPeek.app's
    /// helper). Casks and npm packages that turn out to need them are refused item by item, by the helper.
    private func adminRefusal(_ plan: BatchPlan, _ settings: RemoteSettings) -> RemoteError? {
        guard plan.needsAdministrator, !settings.allowAdminInstalls else { return nil }
        return RemoteError(.actionsDisabled, host == MacServices.agent
            ? "Admin installs are turned off on this Mac. Its admin can turn them on: sudo macpeek-agent set admin-installs on"
            : "Admin installs are turned off on this Mac. Turn them on in MacPeek ▸ Settings ▸ Remote Management ▸ Allow admin installs.")
    }

    static func outcome(_ result: ContainerActionResult) -> String {
        switch result {
        case .done: return "Done"
        case .changed(let reason): return "Refused: \(reason)"
        case .failed(let reason): return "Failed: \(reason)"
        }
    }

    static func outcome(_ result: TerminationResult) -> String {
        switch result {
        case .terminated: return "Done"
        case .alreadyExited: return "Already exited"
        case .resourceAlreadyReleased: return "Already released"
        case .permissionDenied: return "Refused: permission denied"
        case .targetChanged: return "Refused: the process changed"
        case .stillRunning: return "Still running"
        case .failed(let message): return "Failed: \(message)"
        }
    }
}

/// Keeps the previous reading's counters between requests, so a rate (CPU, GPU time, power) can be computed over the
/// interval since the last request from any console.
final class IntervalSampler<State: Sendable, Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var state: State
    private var last: Date?
    private let reading: @Sendable (State, TimeInterval) async throws -> (Value, State)

    init(initial: State, reading: @escaping @Sendable (State, TimeInterval) async throws -> (Value, State)) {
        self.state = initial
        self.reading = reading
    }

    func read() async throws -> Value {
        let now = Date()
        let (previous, interval) = snapshotState(now: now)
        let (value, next) = try await reading(previous, interval)
        store(next, at: now)
        return value
    }

    private func snapshotState(now: Date) -> (State, TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        return (state, last.map { now.timeIntervalSince($0) } ?? 0)
    }

    private func store(_ next: State, at date: Date) {
        lock.lock(); defer { lock.unlock() }
        state = next
        last = date
    }
}

/// One sensor reader for the agent (it holds the SMC connection), created on first use.
enum SystemSensorShared {
    static let reader: SensorReading = SystemSensorReader()
}

/// One power sampler for the agent, created on first use (it subscribes to macOS's energy counters).
enum GPUPowerShared {
    #if canImport(Darwin)
    static let sampler: PowerSampling? = IOReportPowerSampler()
    #else
    static let sampler: PowerSampling? = nil
    #endif

    /// Metal's facts (family, memory the GPU may use) barely change, so they are re-read at most once a minute; that
    /// still picks up an external GPU attached while the agent runs.
    #if canImport(Metal)
    static let deviceFacts: GPUDeviceFactsReading? = RefreshingDeviceFacts(reader: MetalDeviceFactsReader())
    #else
    static let deviceFacts: GPUDeviceFactsReading? = nil
    #endif
}

/// Reuses a reader's facts for `lifetime` seconds before reading them again.
final class RefreshingDeviceFacts: GPUDeviceFactsReading, @unchecked Sendable {
    private let reader: GPUDeviceFactsReading
    private let lifetime: TimeInterval
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var cached: (facts: [GPUDeviceFacts], at: Date)?

    init(reader: GPUDeviceFactsReading, lifetime: TimeInterval = 60, now: @escaping @Sendable () -> Date = { Date() }) {
        self.reader = reader
        self.lifetime = lifetime
        self.now = now
    }

    func facts() -> [GPUDeviceFacts] {
        lock.lock(); defer { lock.unlock() }
        let date = now()
        if let cached, date.timeIntervalSince(cached.at) < lifetime { return cached.facts }
        let facts = reader.facts()
        cached = (facts, date)
        return facts
    }
}
