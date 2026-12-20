import XCTest
import MacPeekCore
import CPUPeekKit
import DiskPeekKit
import ProcessPeekKit
import DNSPeekKit
import NetPeekKit
import USBPeekKit
import ContainerPeekKit
import GPUPeekKit
import ModelPeekKit
import CleanPeekKit
import VitalsKit
import RemoteCrypto
import RemoteProtocol
@testable import RemoteAgent

/// The operations added for ContainerPeek, GPUPeek, ModelPeek and the NetPeek/DNSPeek/USBPeek/ProcessPeek extensions.
final class NewPeeksAgentTests: XCTestCase {
    private struct Unreadable: Error {}

    private actor Calls {
        private(set) var actions: [String] = []
        func add(_ value: String) { actions.append(value) }
    }

    private static let entry = ProcessEntry(pid: 500, ppid: 1, uid: Int(getuid()), user: "me", state: "S",
                                            startTime: Date(timeIntervalSince1970: 1_700_000_000), elapsed: "01:00",
                                            cpuPercent: 0, residentKB: 10, executable: "node")
    private static let container = ContainerInfo(id: String(repeating: "a", count: 64), name: "web", image: "nginx", state: .running,
                                                 status: "Up", ports: [], composeProject: nil, composeService: nil, createdAt: nil)
    private static let image = ImageInfo(imageID: String(repeating: "b", count: 64), repository: "nginx", tag: "1.25", sizeText: "192MB",
                                          sizeBytes: 192_000_000, createdSince: nil, createdAt: nil)
    private static let gpuSnapshot = GPUSnapshot(gpus: [], processes: [], power: PowerReading(cpuWatts: 1, gpuWatts: 2, neuralEngineWatts: 0, intervalSeconds: 1),
                                                 powerNote: nil, hasNeuralEngine: true)

    private func handler(_ calls: Calls) -> RequestHandler {
        let entry = Self.entry
        let readers = AgentReaders(
            device: { DeviceInfo(computerName: "Studio", localHostName: "studio", modelIdentifier: nil, macOSVersion: "15.1", bootTime: nil) },
            cpuTopology: { CPUTopology(chip: "M2", logicalCores: 8, groups: []) },
            cpuSnapshot: { throw Unreadable() }, memory: { throw Unreadable() }, processUsage: { throw Unreadable() },
            volumes: { throw Unreadable() }, networkCounters: { throw Unreadable() }, networkSnapshot: { throw Unreadable() },
            ports: { [] }, processes: { ProcessSnapshot(entries: [entry]) }, sleep: { throw Unreadable() },
            networkExtras: { NetExtras(proxy: nil, vpns: [], tailscale: nil, tailscaleNote: nil, preferredWiFi: ["Home"]) },
            dnsOverrides: { DNSOverrides(hostsEntries: [], hostsNote: nil, resolverFiles: [], resolverNote: nil) },
            bluetooth: { BluetoothReport(poweredOn: true, devices: []) },
            processOrigin: { _, _ in ProcessOrigin(kind: .other, job: nil, details: nil, viaPID: nil) },
            openFiles: { process in OpenFilesReport(pid: process.pid, files: [OpenFile(descriptor: "cwd", type: "DIR", name: "/tmp")], truncated: false, note: nil) },
            containers: { ContainerSnapshot(engines: [], virtualMachines: [], vmProcesses: [], notes: []) },
            images: { ImageSnapshot(executable: "/usr/local/bin/docker", context: nil, status: .running, images: [Self.image]) },
            gpu: { Self.gpuSnapshot },
            models: { ModelSnapshot(runners: []) },
            modelLibrary: { ModelLibrarySnapshot(libraries: [RunnerLibrary(runner: .ollama, models: [Self.storedModel], note: nil)]) },
            volumeIO: { [VolumeIOCounters(path: "/Volumes/Backup", device: "disk4", bytesRead: 10, bytesWritten: 20)] })
        let actions = AgentActions(freePort: { _, _ in .terminated }, quitProcess: { _, _ in .terminated },
                                   containerAction: { action, container, _ in
                                       await calls.add("\(action.rawValue) \(container.name)")
                                       return .done
                                   },
                                   imageRemove: { image in
                                       await calls.add("rm \(image.target)")
                                       return .done
                                   },
                                   containerRun: { image, options in
                                       await calls.add("run \(image.target) \(options.name ?? "-")")
                                       return .started(containerID: String(repeating: "c", count: 64))
                                   },
                                   modelAction: { action, model in
                                       await calls.add("\(action.rawValue) \(model.name)")
                                       return .done
                                   })
        return RequestHandler(readers: readers, actions: actions, agentVersion: "0.4.0")
    }

    private static let storedModel = StoredModel(runner: .ollama, name: "llama3.2:latest", sizeBytes: 2_000_000_000, digest: "a80c4f17acd5",
                                                 isLoaded: true)

    private func console(_ role: ConsoleRole) -> PairedConsole {
        PairedConsole(identity: DeviceIdentity(name: "Laptop").publicIdentity, role: role, pairedAt: Date())
    }

    private let allowed = RemoteSettings(isEnabled: true, allowActions: true)

    func testCapabilitiesReportTheMacsOwnServices() async throws {
        var readers = handler(Calls()).readers
        readers.remoteLogin = { true }
        readers.historyAndAlerts = { (history: true, alerts: false) }
        let agent = RequestHandler(readers: readers, actions: handler(Calls()).actions, agentVersion: "agent 2.1.0", host: MacServices.agent)
        let settings = RemoteSettings(isEnabled: true, allowActions: true, allowFromAnywhere: true, tunnels: .sshOnly, allowInstalls: false)
        // A view-only console may do nothing, but still sees what the Mac's person turned on.
        let capabilities = try await agent.handle(.request(.capabilities), from: console(.viewOnly), settings: settings)
            .response.body(Capabilities.self)
        XCTAssertFalse(capabilities.actionsAllowed)
        XCTAssertEqual(capabilities.services, MacServices(host: "agent", allowActions: true, allowInstalls: false, allowFromAnywhere: true,
                                                          tunnels: .sshOnly, remoteLogin: true, history: true, alerts: false,
                                                          allowAdminInstalls: false, allowRunbooks: false))
        XCTAssertTrue(capabilities.services?.isAgent ?? false)
        // The app is the default host, without history and alerts switches unless it reads them.
        let app = try await handler(Calls()).handle(.request(.capabilities), from: console(.viewOnly), settings: allowed)
            .response.body(Capabilities.self)
        XCTAssertEqual(app.services?.host, MacServices.app)
        XCTAssertNil(app.services?.history)
    }

    func testRemoteLoginParsesLaunchctl() {
        XCTAssertEqual(RemoteLogin.parse("disabled services = {\n\t\"com.openssh.sshd\" => enabled\n}"), true)
        XCTAssertEqual(RemoteLogin.parse("\t\"com.openssh.sshd\" => disabled"), false)
        XCTAssertEqual(RemoteLogin.parse("\t\"com.openssh.sshd\" => false"), true)
        XCTAssertEqual(RemoteLogin.parse("\t\"com.openssh.sshd\" => true"), false)
        XCTAssertEqual(RemoteLogin.parse("disabled services = {\n}"), false)
        XCTAssertNil(RemoteLogin.parse(nil))
    }

    func testNewReadsAreAnsweredAndAdvertised() async throws {
        let handler = handler(Calls())
        let capabilities = try await handler.handle(.request(.capabilities), from: console(.viewOnly), settings: allowed)
            .response.body(Capabilities.self)
        for operation in [Operation.networkExtras, .dnsOverrides, .bluetooth, .processOrigin, .processOpenFiles, .containers, .gpu, .models, .diskIO, .containerAction] {
            XCTAssertTrue(capabilities.operations.contains(operation), operation.rawValue)
        }
        let extras = try await handler.handle(.request(.networkExtras), from: console(.viewOnly), settings: allowed).response.body(NetExtras.self)
        XCTAssertEqual(extras.preferredWiFi, ["Home"])
        let gpu = try await handler.handle(.request(.gpu), from: console(.viewOnly), settings: allowed).response.body(GPUSnapshot.self)
        XCTAssertEqual(gpu, Self.gpuSnapshot)
        _ = try await handler.handle(.request(.containers), from: console(.viewOnly), settings: allowed).response.body(ContainerSnapshot.self)
        _ = try await handler.handle(.request(.models), from: console(.viewOnly), settings: allowed).response.body(ModelSnapshot.self)
        _ = try await handler.handle(.request(.dnsOverrides), from: console(.viewOnly), settings: allowed).response.body(DNSOverrides.self)
        _ = try await handler.handle(.request(.bluetooth), from: console(.viewOnly), settings: allowed).response.body(BluetoothReport.self)
        let io = try await handler.handle(.request(.diskIO), from: console(.viewOnly), settings: allowed).response.body([VolumeIOCounters].self)
        XCTAssertEqual(io.first?.device, "disk4")
    }

    func testProcessOriginOnlyForTheSameProcess() async throws {
        let handler = handler(Calls())
        let report = try await handler.handle(try .request(.processOrigin, body: ProcessRequest(process: Self.entry)), from: console(.viewOnly),
                                              settings: allowed).response.body(ProcessOriginReport.self)
        XCTAssertEqual(report.origin.kind, .other)
        XCTAssertFalse(report.advice.reasons.isEmpty)
        let files = try await handler.handle(try .request(.processOpenFiles, body: ProcessRequest(process: Self.entry)), from: console(.viewOnly),
                                             settings: allowed).response.body(OpenFilesReport.self)
        XCTAssertEqual(files.workingDirectory, "/tmp")

        let reused = ProcessEntry(pid: 500, ppid: 1, uid: 501, user: "me", state: "S", startTime: Date(timeIntervalSince1970: 1_800_000_000),
                                  elapsed: "00:01", cpuPercent: 0, residentKB: 1, executable: "other")
        let refused = await handler.handle(try .request(.processOpenFiles, body: ProcessRequest(process: reused)), from: console(.viewOnly),
                                           settings: allowed).response
        XCTAssertEqual(refused.kind, .error)
        XCTAssertEqual(try refused.body(RemoteError.self).code, .unavailable)
    }

    func testContainerActionIsGatedLikeOtherActions() async throws {
        let calls = Calls()
        let handler = handler(calls)
        let request = try Envelope.request(.containerAction, body: ContainerActionRequest(action: .stop, container: Self.container, engine: .docker))

        let viewOnly = await handler.handle(request, from: console(.viewOnly), settings: allowed)
        XCTAssertEqual(try viewOnly.response.body(RemoteError.self).code, .notPermitted)
        XCTAssertEqual(viewOnly.record?.outcome.hasPrefix("Refused"), true)

        let off = await handler.handle(request, from: console(.viewAndAct), settings: RemoteSettings(isEnabled: true, allowActions: false))
        XCTAssertEqual(try off.response.body(RemoteError.self).code, .actionsDisabled)
        let none = await calls.actions
        XCTAssertTrue(none.isEmpty)

        let done = await handler.handle(request, from: console(.viewAndAct), settings: allowed)
        XCTAssertEqual(try done.response.body(ContainerActionResponse.self).result, .done)
        XCTAssertEqual(done.record?.event, "Stop container web (Docker)")
        XCTAssertEqual(done.record?.outcome, "Done")
        let performed = await calls.actions
        XCTAssertEqual(performed, ["stop web"])

        let bad = ContainerInfo(id: "--force", name: "x", image: "", state: .running, status: "", ports: [], composeProject: nil,
                                composeService: nil, createdAt: nil)
        let invalid = await handler.handle(try .request(.containerAction, body: ContainerActionRequest(action: .remove, container: bad, engine: .docker)),
                                           from: console(.viewAndAct), settings: allowed)
        XCTAssertEqual(try invalid.response.body(RemoteError.self).code, .invalidPayload)
        let after = await calls.actions
        XCTAssertEqual(after.count, 1)
    }

    func testImageOperationsAreListedAndImageActionsAreGated() async throws {
        XCTAssertTrue(Operation.reads.contains(.images))
        XCTAssertTrue(Operation.actions.contains(.imageRemove))
        XCTAssertTrue(Operation.actions.contains(.containerRun))
        XCTAssertFalse(Operation.reads.contains(.imageRemove))

        let calls = Calls()
        let handler = handler(calls)
        let image = ImageInfo(imageID: String(repeating: "b", count: 64), repository: "nginx", tag: "1.25", sizeText: "192MB", sizeBytes: 192_000_000,
                              createdSince: nil, createdAt: nil)
        let remove = try Envelope.request(.imageRemove, body: ImageRemoveRequest(image: image))
        let run = try Envelope.request(.containerRun, body: ContainerRunRequest(image: image, options: ContainerRunOptions(name: "web")))

        // A read answers for a view-only console; the actions do not.
        let listed = await handler.handle(.request(.images), from: console(.viewOnly), settings: allowed)
        XCTAssertEqual(try listed.response.body(ImageSnapshot.self).images.count, 1)
        for request in [remove, run] {
            let viewOnly = await handler.handle(request, from: console(.viewOnly), settings: allowed)
            XCTAssertEqual(try viewOnly.response.body(RemoteError.self).code, .notPermitted)
            let off = await handler.handle(request, from: console(.viewAndAct), settings: RemoteSettings(isEnabled: true, allowActions: false))
            XCTAssertEqual(try off.response.body(RemoteError.self).code, .actionsDisabled)
        }
        let none = await calls.actions
        XCTAssertTrue(none.isEmpty)

        let removed = await handler.handle(remove, from: console(.viewAndAct), settings: allowed)
        XCTAssertEqual(try removed.response.body(ImageRemoveResponse.self).result, .done)
        XCTAssertEqual(removed.record?.event, "Delete image nginx:1.25")
        XCTAssertEqual(removed.record?.outcome, "Done")
        let started = await handler.handle(run, from: console(.viewAndAct), settings: allowed)
        XCTAssertEqual(try started.response.body(ContainerRunResponse.self).result, .started(containerID: String(repeating: "c", count: 64)))
        XCTAssertEqual(started.record?.event, "Run container from nginx:1.25")
        let performed = await calls.actions
        XCTAssertEqual(performed, ["rm nginx:1.25", "run nginx:1.25 web"])
    }

    func testImageActionsRefuseInvalidInputBeforeRunningAnything() async throws {
        let calls = Calls()
        let handler = handler(calls)
        let bad = ImageInfo(imageID: "--force", repository: "x", tag: "y", sizeText: "", sizeBytes: nil, createdSince: nil, createdAt: nil)
        let good = ImageInfo(imageID: String(repeating: "b", count: 64), repository: "nginx", tag: "1.25", sizeText: "", sizeBytes: nil,
                             createdSince: nil, createdAt: nil)
        let requests: [Envelope] = [
            try .request(.imageRemove, body: ImageRemoveRequest(image: bad)),
            try .request(.containerRun, body: ContainerRunRequest(image: bad, options: ContainerRunOptions())),
            try .request(.containerRun, body: ContainerRunRequest(image: good, options: ContainerRunOptions(name: "--privileged"))),
            try .request(.containerRun, body: ContainerRunRequest(image: good, options: ContainerRunOptions(ports: [RunPort(hostPort: 0, containerPort: 80)]))),
        ]
        for request in requests {
            let refused = await handler.handle(request, from: console(.viewAndAct), settings: allowed)
            XCTAssertEqual(try refused.response.body(RemoteError.self).code, .invalidPayload)
            XCTAssertEqual(refused.record?.outcome.hasPrefix("Refused"), true)
        }
        let performed = await calls.actions
        XCTAssertTrue(performed.isEmpty)
    }

    func testModelLibraryIsReadAndModelActionsAreGated() async throws {
        XCTAssertTrue(Operation.reads.contains(.modelLibrary))
        XCTAssertTrue(Operation.actions.contains(.modelAction))
        let calls = Calls()
        let handler = handler(calls)
        let listed = await handler.handle(.request(.modelLibrary), from: console(.viewOnly), settings: allowed)
        XCTAssertEqual(try listed.response.body(ModelLibrarySnapshot.self).modelCount, 1)

        let unload = try Envelope.request(.modelAction, body: ModelActionRequest(action: .unload, model: Self.storedModel))
        let viewOnly = await handler.handle(unload, from: console(.viewOnly), settings: allowed)
        XCTAssertEqual(try viewOnly.response.body(RemoteError.self).code, .notPermitted)
        let off = await handler.handle(unload, from: console(.viewAndAct), settings: RemoteSettings(isEnabled: true, allowActions: false))
        XCTAssertEqual(try off.response.body(RemoteError.self).code, .actionsDisabled)
        let bad = StoredModel(runner: .ollama, name: "--help", isLoaded: false)
        let invalid = await handler.handle(try .request(.modelAction, body: ModelActionRequest(action: .delete, model: bad)),
                                           from: console(.viewAndAct), settings: allowed)
        XCTAssertEqual(try invalid.response.body(RemoteError.self).code, .invalidPayload)
        let none = await calls.actions
        XCTAssertTrue(none.isEmpty)

        let done = await handler.handle(unload, from: console(.viewAndAct), settings: allowed)
        XCTAssertEqual(try done.response.body(ModelActionResponse.self).result, .done)
        XCTAssertEqual(done.record?.event, "Unload Ollama model llama3.2:latest")
        XCTAssertEqual(done.record?.outcome, "Done")
        let performed = await calls.actions
        XCTAssertEqual(performed, ["unload llama3.2:latest"])
    }

    func testIntervalSamplerPassesThePreviousState() async throws {
        let sampler = IntervalSampler<Int, String>(initial: 0) { previous, interval in
            ("\(previous)/\(interval > 0)", previous + 1)
        }
        let first = try await sampler.read()
        let second = try await sampler.read()
        XCTAssertEqual(first, "0/false")
        XCTAssertEqual(second, "1/true")
    }

    func testCleanReportIsReadAndCleanRunIsGated() async throws {
        XCTAssertTrue(Operation.reads.contains(.cleanReport))
        XCTAssertTrue(Operation.actions.contains(.cleanRun))
        let calls = Calls()
        var readers = handler(calls).readers
        let item = CleanItem(category: .cachesAndLogs, rule: "cache.app", title: "Editor cache", detail: "", path: "/Users/me/Library/Caches/x",
                             sizeBytes: 5_000_000, safety: .safe, method: .deleteContents, isSelectedByDefault: true)
        readers.cleanReport = { refresh in CleanReport(scanID: refresh ? "fresh" : "s1", items: [item], finishedAt: Date()) }
        var actions = handler(calls).actions
        actions.clean = { request, by in
            await calls.add("clean \(request.itemIDs.joined()) by \(by)")
            guard request.scanID == "s1" else { throw CleanError(.staleScan, "Scan again.") }
            return CleanRun(startedAt: Date(), finishedAt: Date(), requestedBy: by,
                            results: [CleanItemResult(itemID: item.id, title: item.title, category: item.category, sizeBytes: item.sizeBytes, outcome: .deleted)])
        }
        let handler = RequestHandler(readers: readers, actions: actions, agentVersion: "2.5.0")

        let report = await handler.handle(try .request(.cleanReport, body: CleanReportRequest(refresh: true)), from: console(.viewOnly), settings: allowed)
        XCTAssertEqual(try report.response.body(CleanReport.self).scanID, "fresh")

        let request = try Envelope.request(.cleanRun, body: CleanRequest(scanID: "s1", itemIDs: [item.id]))
        let viewOnly = await handler.handle(request, from: console(.viewOnly), settings: allowed)
        XCTAssertEqual(try viewOnly.response.body(RemoteError.self).code, .notPermitted)
        let off = await handler.handle(request, from: console(.viewAndAct), settings: RemoteSettings(isEnabled: true, allowActions: false))
        XCTAssertEqual(try off.response.body(RemoteError.self).code, .actionsDisabled)
        let none = await calls.actions
        XCTAssertTrue(none.isEmpty)

        let done = await handler.handle(request, from: console(.viewAndAct), settings: allowed)
        XCTAssertEqual(try done.response.body(CleanRunResponse.self).run.deletedBytes, 5_000_000)
        XCTAssertEqual(done.record?.event, "Clean 1 item (CleanPeek)")
        XCTAssertEqual(done.record?.outcome, "Deleted 5.0 MB")

        let stale = await handler.handle(try .request(.cleanRun, body: CleanRequest(scanID: "old", itemIDs: [item.id])),
                                         from: console(.viewAndAct), settings: allowed)
        XCTAssertEqual(try stale.response.body(RemoteError.self).code, .unavailable)
        XCTAssertEqual(stale.record?.outcome, "Refused: Scan again.")
    }

    func testOlderConsolesDoNotGetNewAlertKinds() async throws {
        var readers = handler(Calls()).readers
        readers.alerts = {
            [AlertEvent(kind: .lowDiskSpace, time: Date(), title: "Disk", message: "Full"),
             AlertEvent(kind: .thermal, time: Date(), title: "Hot", message: "Hot")]
        }
        let handler = RequestHandler(readers: readers, actions: handler(Calls()).actions, agentVersion: "2.5.0")
        let old = await handler.handle(.request(.alerts), from: console(.viewOnly), settings: allowed)
        XCTAssertEqual(try old.response.body([AlertEvent].self).map(\.kind), [.thermal])
        let new = await handler.handle(try .request(.alerts, body: AlertsRequest(generation: AlertEvent.Kind.currentGeneration)),
                                       from: console(.viewOnly), settings: allowed)
        XCTAssertEqual(try new.response.body([AlertEvent].self).map(\.kind), [.lowDiskSpace, .thermal])
    }
}
