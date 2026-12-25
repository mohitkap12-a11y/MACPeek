import XCTest
import MacPeekCore
import RemoteCrypto
import RemoteProtocol
import VitalsKit
@testable import RemoteAgent

final class IncidentAgentTests: XCTestCase {
    private struct Unreadable: Error {}
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("incident-agent-" + UUID().uuidString)

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func handler(_ recorder: IncidentRecorder?) -> RequestHandler {
        var readers = AgentReaders(
            device: { DeviceInfo(computerName: "Studio", localHostName: "studio", modelIdentifier: nil, macOSVersion: "15.1", bootTime: nil) },
            cpuTopology: { .init(chip: "M2", logicalCores: 8, groups: []) },
            cpuSnapshot: { throw Unreadable() }, memory: { throw Unreadable() }, processUsage: { throw Unreadable() },
            volumes: { throw Unreadable() }, networkCounters: { throw Unreadable() }, networkSnapshot: { throw Unreadable() },
            ports: { [] }, processes: { .init(entries: []) }, sleep: { throw Unreadable() })
        readers.incidents = recorder
        return RequestHandler(readers: readers, actions: AgentActions(freePort: { _, _ in .terminated }, quitProcess: { _, _ in .terminated }),
                              agentVersion: "2.7.0")
    }

    private func send<Body: Encodable>(_ operation: RemoteProtocol.Operation, _ body: Body, to handler: RequestHandler) async throws -> Envelope {
        let console = PairedConsole(identity: DeviceIdentity(name: "Laptop").publicIdentity, role: .viewOnly, pairedAt: Date())
        return await handler.handle(try Envelope.request(operation, body: body), from: console, settings: RemoteSettings(isEnabled: true, allowActions: false)).0
    }

    func testListGetAndOff() async throws {
        let recorder = IncidentRecorder(sources: .init(processes: { [IncidentProcess(name: "node", cpuPercent: 90, memoryBytes: 1 << 30)] },
                                                       reports: CrashReportFolders(folders: []), bootTime: { .distantPast },
                                                       shutdowns: { [] }, physicalMemoryBytes: nil), folder: folder)
        let handler = handler(recorder)
        var answer = try await send(.incidents, IncidentsRequest(since: .distantPast), to: handler)
        XCTAssertEqual(try answer.body(RemoteError.self).code, .unavailable)

        await recorder.configure(isOn: true, includesReports: true)
        await recorder.offer(VitalsSample(time: Date(), pressure: .critical))
        answer = try await send(.incidents, IncidentsRequest(since: .distantPast), to: handler)
        let list = try answer.body([Incident].self)
        XCTAssertEqual(list.map(\.kind), [.memory])
        XCTAssertEqual(list[0].samples, [])

        answer = try await send(.incident, IncidentRequest(id: list[0].id), to: handler)
        XCTAssertEqual(try answer.body(Incident.self).samples.first?.apps.first?.name, "node")
        answer = try await send(.incidentReport, IncidentRequest(id: list[0].id), to: handler)
        XCTAssertEqual(try answer.body(RemoteError.self).code, .unavailable)
        answer = try await send(.incident, IncidentRequest(id: UUID()), to: handler)
        XCTAssertEqual(try answer.body(RemoteError.self).code, .unavailable)

        answer = try await send(.capabilities, IncidentsRequest(since: .distantPast), to: handler)
        let capabilities = try answer.body(Capabilities.self)
        XCTAssertEqual(capabilities.services?.incidents, true)
        XCTAssertTrue(capabilities.operations.contains(.incidents))
    }

    func testProcessListKeepsNamesWithSpacesAndReplacesWhatItMayMeasure() async throws {
        struct PS: CommandRunning {
            func run(_ executable: String, _ arguments: [String]) async throws -> CommandOutput {
                CommandOutput(stdout: """
                  412   9.1 1672304 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
                 7001 118.0  204800 /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)
                 7002   0.0    1024 -zsh
                garbage
                """, stderr: "", status: 0)
            }
        }
        struct Usage: ProcessUsageReading {
            func read(isCancelled: @Sendable () -> Bool) throws -> ProcessUsageSnapshot {
                ProcessUsageSnapshot(usages: [ProcessUsage(pid: 7001, name: "x", cpuTimeNanoseconds: 1, memoryFootprintBytes: 5 << 30)], unreadable: 1)
            }
        }
        let rows = try await IncidentProcessReader(runner: PS(), usage: Usage()).read()
        XCTAssertEqual(rows.map(\.name), ["WindowServer", "Google Chrome Helper (Renderer)", "zsh"])
        XCTAssertEqual(rows.map(\.memoryBytes), [1_712_439_296, 5 << 30, 1_048_576] as [UInt64])
        XCTAssertEqual(rows.map(\.cpuPercent), [9.1, 118, 0])
    }
}
