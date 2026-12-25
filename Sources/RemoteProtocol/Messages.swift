import Foundation
import MacPeekCore
import PortPeekKit
import ProcessPeekKit
import ContainerPeekKit
import RemoteCrypto
import BatchKit
import ModelPeekKit
import UpdatePeekKit
import CleanPeekKit
import RunbookKit

/// What a MacPeek Remote console and a Mac's agent say to each other. Version 2 (accounts) only adds: the envelope
/// stays at version 1, so older consoles and agents keep talking, and an agent that speaks version 2 lists the
/// `workspace.*` operations in its capabilities.
public enum RemoteProtocolVersion {
    /// The envelope format, checked on every request.
    public static let current = 1
    /// The newest protocol this agent speaks, reported in `agent.capabilities`.
    public static let features = 2
}

/// What a request asks for. Reads return the Kits' own models (raw counters where a rate needs two readings, so the
/// console computes rates with the same samplers MacPeek uses); actions change something and need permission.
public struct Operation: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }

    public static let capabilities: Operation = "agent.capabilities"
    public static let deviceInfo: Operation = "device.info"
    public static let cpuTopology: Operation = "cpu.topology"
    public static let cpuSnapshot: Operation = "cpu.snapshot"
    public static let memoryStats: Operation = "memory.stats"
    public static let processUsage: Operation = "process.usage"
    public static let diskVolumes: Operation = "disk.volumes"
    /// Bytes read and written by the drive behind each volume (`[VolumeIOCounters]`), for per-drive disk activity.
    public static let diskIO: Operation = "disk.io"
    public static let networkCounters: Operation = "network.counters"
    public static let networkSnapshot: Operation = "network.snapshot"
    public static let ports: Operation = "ports.list"
    public static let processes: Operation = "processes.list"
    public static let sleep: Operation = "sleep.snapshot"
    public static let dnsConfiguration: Operation = "dns.configuration"
    /// Asks one of the Mac's own DNS servers for a name, as DNSPeek's "Test" does.
    public static let dnsProbe: Operation = "dns.probe"
    /// Proxy, VPN, Tailscale and remembered Wi-Fi networks (NetPeek).
    public static let networkExtras: Operation = "network.extras"
    /// `/etc/hosts` and `/etc/resolver/*` (DNSPeek).
    public static let dnsOverrides: Operation = "dns.overrides"
    /// Bluetooth devices and battery levels (USBPeek).
    public static let bluetooth: Operation = "bluetooth.devices"
    /// How a process was started and whether ending it looks safe (ProcessPeek). Body: `ProcessRequest`.
    public static let processOrigin: Operation = "processes.origin"
    /// A process's open files (ProcessPeek). Body: `ProcessRequest`.
    public static let processOpenFiles: Operation = "processes.openFiles"
    /// Containers, VMs and hypervisor processes (ContainerPeek).
    public static let containers: Operation = "containers.snapshot"
    /// GPU load and memory, GPU clients, and CPU/GPU/Neural Engine power (GPUPeek).
    public static let gpu: Operation = "gpu.snapshot"
    /// Local LLM runners and their loaded models (ModelPeek).
    public static let models: Operation = "models.snapshot"
    /// The models Ollama and LM Studio have on disk, loaded or not (`ModelLibrarySnapshot`).
    public static let modelLibrary: Operation = "models.library"
    /// Unloads or deletes one Ollama or LM Studio model. Body: `ModelActionRequest`.
    public static let modelAction: Operation = "models.action"
    /// Temperatures, fans and whole-Mac power (CPUPeek, GPUPeek). Answer: `SensorSnapshot`.
    public static let sensors: Operation = "sensors.snapshot"
    /// The Mac's own 24-hour history of CPU, memory, network, GPU, temperature and power. Body: `VitalsHistoryRequest`;
    /// answer: `[VitalsPoint]`. Unavailable while the person has history turned off.
    public static let vitalsHistory: Operation = "vitals.history"
    /// The alerts the Mac raised itself (runaway processes, memory growth, pressure, swap, network, heat), newest first.
    /// Answer: `[AlertEvent]`. Unavailable while the person has alerts turned off.
    public static let alerts: Operation = "alerts.recent"
    /// What went wrong on this Mac in the last 30 days, with what was running: spikes, crashes and restarts nobody asked for.
    /// Body: `IncidentsRequest`; answer: `[Incident]`, newest first, without samples. Unavailable while the person has
    /// incidents turned off. MacPeek 2.7 and later.
    public static let incidents: Operation = "incidents.list"
    /// One incident with its samples. Body: `IncidentRequest`; answer: `Incident`.
    public static let incident: Operation = "incidents.get"
    /// The full crash or panic report of one incident, read from macOS's own file now. Body: `IncidentRequest`; answer:
    /// `IncidentReportText`.
    public static let incidentReport: Operation = "incidents.report"
    public static let freePort: Operation = "ports.free"
    /// Starts, stops, restarts, pauses, resumes or removes one container. Body: `ContainerActionRequest`.
    public static let containerAction: Operation = "containers.action"
    /// The Docker engine's images and which containers use them (ContainerPeek).
    public static let images: Operation = "containers.images"
    /// Deletes one image, or one of its tags. Body: `ImageRemoveRequest`.
    public static let imageRemove: Operation = "images.remove"
    /// Starts a container from an image, with a name and published ports only. Body: `ContainerRunRequest`.
    public static let containerRun: Operation = "containers.run"
    public static let quitProcess: Operation = "processes.quit"
    /// Which workspace (account) this Mac belongs to, its revocation list number and a fresh claim.
    public static let workspaceStatus: Operation = "workspace.status"
    /// Hands the Mac a newer revocation list for its workspace.
    public static let workspaceRevocations: Operation = "workspace.revocations"
    /// Turns this connection into a tunnel to a TCP port on the Mac's own `127.0.0.1` (Pro, macpeek-remote docs/PRO.md §5).
    /// Body: `TunnelOpenRequest`. After its answer the connection carries only that port's bytes (`TunnelFraming`).
    public static let tunnelOpen: Operation = "tunnel.open"
    /// Whether each item of a batch can be installed on this Mac (Homebrew, Ollama, container images). Body: `BatchPlan`;
    /// answer: `[BatchItemCheck]`. Reads only: nothing is installed.
    public static let batchPreflight: Operation = "batch.preflight"
    /// The batches this Mac ran recently, or one of them. Body: `BatchStatusRequest`; answer: `[BatchStatus]`.
    public static let batchStatus: Operation = "batch.status"
    /// Starts installing a batch; answers at once with its `BatchStatus`. Body: `BatchPlan`. Gated by "Allow actions"
    /// and "Allow installs".
    public static let batchStart: Operation = "batch.start"
    /// Stops a batch. Body: `BatchStatusRequest` with an id; answer: `[BatchStatus]`.
    public static let batchCancel: Operation = "batch.cancel"
    /// What is out of date on the Mac: macOS updates, Homebrew and global npm packages (UpdatePeek). Body:
    /// `UpdatesRequest`; answer: `UpdatesSnapshot`. Answers at once from the last check; a check runs in the background
    /// when there is none younger than an hour, or on `refresh` (at most once a minute). MacPeek 2.3 and later.
    public static let updates: Operation = "updates.snapshot"
    /// What can be removed safely (CleanPeek). Body: `CleanReportRequest`; answer: `CleanReport`. Answers at once with the
    /// last scan (and the running scan's progress); a scan runs in the background when there is none younger than six
    /// hours, or on `refresh`. MacPeek 2.5 and later.
    public static let cleanReport: Operation = "clean.report"
    /// The cleans this Mac ran, newest first. Answer: `[CleanRun]`.
    public static let cleanHistory: Operation = "clean.history"
    /// Removes items of the latest scan. Body: `CleanRequest`; answer: `CleanRunResponse`. The Mac checks every item again
    /// and refuses a list from an older scan.
    public static let cleanRun: Operation = "clean.run"
    /// Runs a saved script (MacPeek Remote Ultra). Body: `RunbookRequest`; answers at once with its `RunbookStatus`. Gated
    /// by "Allow actions" and "Allow runbooks". MacPeek 2.7 and later.
    public static let runbookStart: Operation = "runbook.start"
    /// The runbooks this Mac ran recently, or one of them. Body: `RunbookStatusRequest`; answer: `[RunbookStatus]`.
    public static let runbookStatus: Operation = "runbook.status"
    /// Stops a runbook. Body: `RunbookStatusRequest` with an id; answer: `[RunbookStatus]`.
    public static let runbookCancel: Operation = "runbook.cancel"

    public static let reads: [Operation] = [.capabilities, .deviceInfo, .cpuTopology, .cpuSnapshot, .memoryStats, .processUsage,
                                            .diskVolumes, .networkCounters, .networkSnapshot, .ports, .processes, .sleep,
                                            .dnsConfiguration, .dnsProbe, .networkExtras, .dnsOverrides, .bluetooth,
                                            .processOrigin, .processOpenFiles, .containers, .images, .gpu, .models, .modelLibrary, .diskIO,
                                            .sensors, .vitalsHistory, .alerts, .batchPreflight, .batchStatus, .updates,
                                            .cleanReport, .cleanHistory, .runbookStatus, .incidents, .incident, .incidentReport]
    public static let actions: [Operation] = [.freePort, .quitProcess, .containerAction, .imageRemove, .containerRun,
                                              .batchStart, .batchCancel, .modelAction, .cleanRun, .runbookStart, .runbookCancel]
    /// Account operations: answered by the agent itself, not gated by "Allow actions".
    public static let workspace: [Operation] = [.workspaceStatus, .workspaceRevocations]
    /// Answered by the connection itself, which becomes the tunnel; gated by "Allow tunnels", not "Allow actions".
    public static let tunnels: [Operation] = [.tunnelOpen]

    public var isAction: Bool { Self.actions.contains(self) }
}

/// A request, response or error, sent encrypted inside a `WireMessage.sealed` frame.
public struct Envelope: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case request, response, error }

    public let version: Int
    /// Chosen by the console; a response or error carries its request's id.
    public let id: String
    public let kind: Kind
    public let operation: Operation
    /// The JSON-encoded body: request arguments, a response value or a `RemoteError`.
    public let payload: Data?

    public init(version: Int = RemoteProtocolVersion.current, id: String, kind: Kind, operation: Operation, payload: Data?) {
        self.version = version
        self.id = id
        self.kind = kind
        self.operation = operation
        self.payload = payload
    }

    public static func request(_ operation: Operation, id: String = UUID().uuidString) -> Envelope {
        Envelope(id: id, kind: .request, operation: operation, payload: nil)
    }

    public static func request<Body: Encodable>(_ operation: Operation, body: Body, id: String = UUID().uuidString) throws -> Envelope {
        Envelope(id: id, kind: .request, operation: operation, payload: try JSONEncoder().encode(body))
    }

    public func response<Body: Encodable>(_ body: Body) throws -> Envelope {
        Envelope(id: id, kind: .response, operation: operation, payload: try JSONEncoder().encode(body))
    }

    public func failure(_ error: RemoteError) -> Envelope {
        Envelope(id: id, kind: .error, operation: operation, payload: try? JSONEncoder().encode(error))
    }

    /// The payload decoded as `Body`; throws `RemoteError.invalidPayload` if it is missing or does not match.
    public func body<Body: Decodable>(_ type: Body.Type) throws -> Body {
        guard let payload, let value = try? JSONDecoder().decode(Body.self, from: payload) else {
            throw RemoteError(.invalidPayload, "The \(operation.rawValue) message is missing its body or it is malformed.")
        }
        return value
    }
}

public struct RemoteError: Error, Equatable, Codable, Sendable {
    public enum Code: String, Codable, Sendable {
        case unsupportedVersion, unknownOperation, invalidPayload
        /// This console is paired view-only.
        case notPermitted
        /// The person at the Mac has switched actions off.
        case actionsDisabled
        /// The Mac could not read what was asked for.
        case unavailable
    }

    public let code: Code
    public let message: String

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }
}

/// What this agent can do, sent in answer to `agent.capabilities`.
public struct Capabilities: Equatable, Codable, Sendable {
    public let protocolVersion: Int
    /// The MacPeek version, e.g. "0.2.0".
    public let agentVersion: String
    public let device: DeviceInfo
    public let operations: [Operation]
    /// Whether this console may run actions right now: it is paired to act and the person at the Mac allows actions.
    public let actionsAllowed: Bool
    /// The ports this console may open tunnels to: what the person at the Mac allows, or `.off` for a view-only device.
    /// The same on every route: through the relay each tunnel is its own tunnel stream, which the relay opens only for
    /// Pro and the trial. Nil from a MacPeek without tunnels.
    public let tunnels: TunnelPolicy?
    /// Whether this console may start batches right now: it may act, and the person at the Mac allows actions and
    /// installs. Nil from a MacPeek without batches.
    public let installsAllowed: Bool?
    /// Whether this console may start batches with items that need administrator rights (macOS updates; casks and npm
    /// packages that need them): installs are allowed and the Mac's admin turned on admin installs in `macpeek-agent`.
    /// Nil from a MacPeek before 2.2.
    public let adminInstallsAllowed: Bool?
    /// What this agent understands beyond its operations, e.g. `device.v2` (version 2 device certificates: access caps
    /// and Mac scopes, which MacPeek Remote's AI assistants need). Nil from a MacPeek before 2.1.
    public let features: [String]?
    /// What runs on the Mac (MacPeek.app or macpeek-agent) and what its person allows, whatever this console's own role,
    /// for the console's Services list. Nil from a MacPeek before 2.1.
    public let services: MacServices?
    /// Whether this console may run runbooks right now: it may act, and the person at the Mac allows actions and
    /// runbooks. Nil from a MacPeek before 2.7.
    public let runbooksAllowed: Bool?

    public init(protocolVersion: Int = RemoteProtocolVersion.current, agentVersion: String, device: DeviceInfo,
                operations: [Operation], actionsAllowed: Bool, tunnels: TunnelPolicy? = nil, installsAllowed: Bool? = nil,
                features: [String]? = nil, services: MacServices? = nil, adminInstallsAllowed: Bool? = nil,
                runbooksAllowed: Bool? = nil) {
        self.protocolVersion = protocolVersion
        self.runbooksAllowed = runbooksAllowed
        self.adminInstallsAllowed = adminInstallsAllowed
        self.agentVersion = agentVersion
        self.device = device
        self.operations = operations
        self.actionsAllowed = actionsAllowed
        self.tunnels = tunnels
        self.installsAllowed = installsAllowed
        self.features = features
        self.services = services
    }

    /// Whether this agent understands version 2 device certificates.
    public var supportsDeviceV2: Bool { features?.contains(RemoteFeature.deviceV2) ?? false }
}

/// The Mac's own switches, as its person set them (in MacPeek ▸ Settings ▸ Remote Management, or `macpeek-agent set`),
/// and the macOS services MacPeek Remote's features lean on. Not what one console may do: that is `Capabilities`'
/// `actionsAllowed`, `tunnels` and `installsAllowed`, which also depend on the console's role and the route.
public struct MacServices: Equatable, Codable, Sendable {
    /// `app` (MacPeek.app's Remote Management) or `agent` (the headless `macpeek-agent`). A string, so a later kind
    /// never makes the whole answer unreadable.
    public var host: String
    public var allowActions: Bool
    public var allowInstalls: Bool
    /// `macpeek-agent`'s admin installs. Nil from MacPeek.app and from agents before 2.2.
    public var allowAdminInstalls: Bool?
    public var allowFromAnywhere: Bool
    public var tunnels: TunnelPolicy
    /// macOS Remote Login (the SSH server that SSH and SSH tunnels reach). Nil when it could not be read.
    public var remoteLogin: Bool?
    /// Whether the Mac keeps vitals history and raises alerts. Nil when the host has no such switch.
    public var history: Bool?
    public var alerts: Bool?
    /// "Allow runbooks". Nil from a MacPeek before 2.7.
    public var allowRunbooks: Bool?
    /// Whether the Mac records incidents. Nil from a MacPeek before 2.7.
    public var incidents: Bool?

    public static let app = "app"
    public static let agent = "agent"

    public init(host: String, allowActions: Bool, allowInstalls: Bool, allowFromAnywhere: Bool, tunnels: TunnelPolicy,
                remoteLogin: Bool? = nil, history: Bool? = nil, alerts: Bool? = nil, allowAdminInstalls: Bool? = nil,
                allowRunbooks: Bool? = nil, incidents: Bool? = nil) {
        self.host = host
        self.incidents = incidents
        self.allowRunbooks = allowRunbooks
        self.allowAdminInstalls = allowAdminInstalls
        self.allowActions = allowActions
        self.allowInstalls = allowInstalls
        self.allowFromAnywhere = allowFromAnywhere
        self.tunnels = tunnels
        self.remoteLogin = remoteLogin
        self.history = history
        self.alerts = alerts
    }

    public var isAgent: Bool { host == Self.agent }
}

/// Names in `Capabilities.features`.
public enum RemoteFeature {
    /// Version 2 device certificates: a kind (console or assistant), an access cap and a Mac scope, all enforced here.
    public static let deviceV2 = "device.v2"
    /// Runbooks: `runbook.start`, `runbook.status` and `runbook.cancel`, with the fingerprint check.
    public static let runbooksV1 = "runbook.v1"
    /// Everything this MacPeek understands.
    public static let all = [deviceV2, runbooksV1]
}

/// What the person at the Mac lets tunnels reach ("Allow tunnels"): nothing (the default), its SSH server only, SSH and
/// a list of ports, or any port. Tunnels only ever connect to the Mac's own `127.0.0.1`, never onward to other hosts.
public struct TunnelPolicy: Equatable, Codable, Sendable {
    public enum Mode: String, Codable, Sendable, CaseIterable {
        case off
        case ssh
        case sshAndPorts
        case anyPort
    }

    public static let sshPort = 22
    public static let off = TunnelPolicy(mode: .off)
    public static let sshOnly = TunnelPolicy(mode: .ssh)

    public var mode: Mode
    /// The ports allowed besides SSH in `.sshAndPorts`; ignored otherwise.
    public var ports: [Int]

    public init(mode: Mode, ports: [Int] = []) {
        self.mode = mode
        self.ports = Array(Set(ports.filter(TunnelPolicy.isPort))).sorted()
    }

    public static func isPort(_ port: Int) -> Bool { (1...65_535).contains(port) }

    public var isOn: Bool { mode != .off }

    public func allows(_ port: Int) -> Bool {
        guard Self.isPort(port) else { return false }
        switch mode {
        case .off: return false
        case .ssh: return port == Self.sshPort
        case .sshAndPorts: return port == Self.sshPort || ports.contains(port)
        case .anyPort: return true
        }
    }

    /// "1234, 5432" → [1234, 5432]; nil when any item is not a port number.
    public static func parsePorts(_ text: String) -> [Int]? {
        let items = text.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
        var ports: [Int] = []
        for item in items {
            guard let port = Int(item), isPort(port) else { return nil }
            ports.append(port)
        }
        return ports
    }
}

/// `tunnel.open`: the TCP port on the Mac's `127.0.0.1` to connect to.
public struct TunnelOpenRequest: Equatable, Codable, Sendable {
    public let port: Int

    public init(port: Int) {
        self.port = port
    }
}

/// The answer to `tunnel.open`: the tunnel is open, and from the next frame on the connection carries its bytes.
public struct TunnelOpenResponse: Equatable, Codable, Sendable {
    public let port: Int

    public init(port: Int) {
        self.port = port
    }
}

/// A connection after `tunnel.open` succeeded: each frame (`Framing`) is one `SecureChannel.seal` of a piece of the TCP
/// stream, with no JSON around it. A sealed empty piece means that side's TCP connection ended; then the connection
/// closes. Either side may also just close the transport.
public enum TunnelFraming {
    /// The most bytes of the stream in one frame.
    public static let chunkSize = 32 * 1024
}

/// `batch.status` and `batch.cancel`: one batch by its id, or (status only) every batch the Mac keeps when nil.
public struct BatchStatusRequest: Equatable, Codable, Sendable {
    public let id: String?

    public init(id: String? = nil) {
        self.id = id
    }
}

/// `dns.probe`: which of the Mac's DNS servers to ask, and for which name. The Mac only asks servers in its own
/// configuration, so a console cannot use it to send queries anywhere else.
public struct DNSProbeRequest: Equatable, Codable, Sendable {
    public let server: String
    public let name: String

    public init(server: String, name: String) {
        self.server = server
        self.name = name
    }
}

/// `vitals.history`: the points from `since` on, merged evenly to at most `maximumCount` (capped at 1,440 by the Mac).
public struct VitalsHistoryRequest: Equatable, Codable, Sendable {
    public let since: Date
    public let maximumCount: Int

    public init(since: Date, maximumCount: Int = 720) {
        self.since = since
        self.maximumCount = maximumCount
    }
}

/// `incidents.list`: the incidents that ended after `since`.
public struct IncidentsRequest: Equatable, Codable, Sendable {
    public let since: Date

    public init(since: Date) { self.since = since }
}

/// `incidents.get` and `incidents.report`.
public struct IncidentRequest: Equatable, Codable, Sendable {
    public let id: UUID

    public init(id: UUID) { self.id = id }
}

public struct IncidentReportText: Equatable, Codable, Sendable {
    public let text: String

    public init(text: String) { self.text = text }
}

/// `workspace.status`, and the answer to `workspace.revocations`.
public struct WorkspaceStatus: Equatable, Codable, Sendable {
    /// Nil while this Mac is in no account (then no console can connect).
    public let workspaceID: String?
    /// The number of the revocation list the Mac holds; 0 for none.
    public let revocationSequence: Int
    /// A claim signed just now, when the Mac belongs to a workspace.
    public let claim: MacClaim?
    /// Always true: every console reaches the Mac through its account. Kept for the console's decoding.
    public let viaWorkspace: Bool

    public init(workspaceID: String?, revocationSequence: Int, claim: MacClaim?, viaWorkspace: Bool) {
        self.workspaceID = workspaceID
        self.revocationSequence = revocationSequence
        self.claim = claim
        self.viaWorkspace = viaWorkspace
    }
}

/// `ports.free`: the port as the console saw it. The Mac re-checks that the same process still owns it before acting.
public struct FreePortRequest: Equatable, Codable, Sendable {
    public let port: PortInfo
    /// SIGKILL instead of SIGTERM. Only ever sent after a graceful attempt, when the person asks for it.
    public let force: Bool

    public init(port: PortInfo, force: Bool = false) {
        self.port = port
        self.force = force
    }
}

/// `processes.quit`: the process as the console saw it. The Mac re-checks its identity before acting.
public struct QuitProcessRequest: Equatable, Codable, Sendable {
    public let process: ProcessEntry
    public let force: Bool

    public init(process: ProcessEntry, force: Bool = false) {
        self.process = process
        self.force = force
    }
}

/// `processes.origin` and `processes.openFiles`: the process as the console saw it. The Mac answers only while that PID
/// still belongs to the same process.
public struct ProcessRequest: Equatable, Codable, Sendable {
    public let process: ProcessEntry

    public init(process: ProcessEntry) {
        self.process = process
    }
}

/// The answer to `processes.origin`.
public struct ProcessOriginReport: Equatable, Codable, Sendable {
    public let origin: ProcessOrigin
    public let advice: KillAdvice

    public init(origin: ProcessOrigin, advice: KillAdvice) {
        self.origin = origin
        self.advice = advice
    }
}

/// `containers.action`: the container as the console saw it. The Mac re-reads it and refuses if it is gone, renamed or
/// in a state where the action does not apply.
public struct ContainerActionRequest: Equatable, Codable, Sendable {
    public let action: ContainerAction
    public let container: ContainerInfo
    public let engine: ContainerEngineKind

    public init(action: ContainerAction, container: ContainerInfo, engine: ContainerEngineKind) {
        self.action = action
        self.container = container
        self.engine = engine
    }
}

public struct ContainerActionResponse: Equatable, Codable, Sendable {
    public let result: ContainerActionResult

    public init(result: ContainerActionResult) {
        self.result = result
    }
}

/// `images.remove`: the image as the console saw it. The Mac lists images again and refuses if it is gone or changed.
public struct ImageRemoveRequest: Equatable, Codable, Sendable {
    public let image: ImageInfo

    public init(image: ImageInfo) {
        self.image = image
    }
}

public struct ImageRemoveResponse: Equatable, Codable, Sendable {
    public let result: ContainerActionResult

    public init(result: ContainerActionResult) {
        self.result = result
    }
}

/// `models.action`: the model as the console saw it. The Mac lists the runner's models again and refuses if it is gone,
/// changed (another digest), or the action does not apply (unloading a model that is not loaded, deleting a loaded one).
public struct ModelActionRequest: Equatable, Codable, Sendable {
    public let action: ModelAction
    public let model: StoredModel

    public init(action: ModelAction, model: StoredModel) {
        self.action = action
        self.model = model
    }
}

public struct ModelActionResponse: Equatable, Codable, Sendable {
    public let result: ModelActionResult

    public init(result: ModelActionResult) {
        self.result = result
    }
}

/// `clean.run`'s answer.
public struct CleanRunResponse: Equatable, Codable, Sendable {
    public let run: CleanRun

    public init(run: CleanRun) {
        self.run = run
    }
}

/// The body of `alerts.recent`. A console that sends none gets only the alert kinds MacPeek 2.4 knew, so an older
/// console never meets a kind it can't decode.
public struct AlertsRequest: Equatable, Codable, Sendable {
    /// The newest alert kinds this console decodes (`AlertEvent.Kind.generation`).
    public var generation: Int
    public init(generation: Int) { self.generation = generation }
}

/// `containers.run`: start a container from an image the console saw, with only the options `ContainerRunOptions` allows.
public struct ContainerRunRequest: Equatable, Codable, Sendable {
    public let image: ImageInfo
    public let options: ContainerRunOptions

    public init(image: ImageInfo, options: ContainerRunOptions) {
        self.image = image
        self.options = options
    }
}

public struct ContainerRunResponse: Equatable, Codable, Sendable {
    public let result: ContainerRunResult

    public init(result: ContainerRunResult) {
        self.result = result
    }
}

public struct ActionResult: Equatable, Codable, Sendable {
    public let result: TerminationResult

    public init(result: TerminationResult) {
        self.result = result
    }
}

/// One frame on the connection. The handshake travels in the clear (it protects itself); everything after it is an
/// `Envelope` encrypted with the session's `SecureChannel`.
public enum WireMessage: Equatable, Codable, Sendable {
    case hello(HandshakeMessage.Hello)
    case reply(HandshakeMessage.Reply)
    case finish(HandshakeMessage.Finish)
    case sealed(Data)
    /// The Mac ended the conversation; the reason is for people, not for program logic.
    case refused(String)

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }

    public static func decoded(from data: Data) throws -> WireMessage { try JSONDecoder().decode(WireMessage.self, from: data) }
}

/// Length-prefixed framing for a byte stream: a 4-byte big-endian length, then that many bytes.
public enum Framing {
    /// Larger frames are refused rather than buffered: a process list is well under this.
    public static let maximumFrameSize = 8 * 1024 * 1024

    public enum Error: Swift.Error, Equatable { case frameTooLarge(Int) }

    public static func frame(_ payload: Data) -> Data {
        withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Data($0) } + payload
    }

    /// Collects bytes as they arrive and hands back whole frames.
    public struct Reader: Sendable {
        private var buffer = Data()

        public init() {}

        public mutating func append(_ bytes: Data) throws -> [Data] {
            buffer.append(bytes)
            var frames: [Data] = []
            while buffer.count >= 4 {
                let header = buffer.prefix(4)
                let length = header.reduce(0) { $0 << 8 | Int($1) }
                guard length <= maximumFrameSize else { throw Framing.Error.frameTooLarge(length) }
                guard buffer.count >= 4 + length else { break }
                frames.append(Data(buffer.dropFirst(4).prefix(length)))
                buffer = Data(buffer.dropFirst(4 + length))
            }
            return frames
        }
    }
}
