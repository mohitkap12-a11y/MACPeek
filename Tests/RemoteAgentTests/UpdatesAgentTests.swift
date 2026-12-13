import XCTest
import MacPeekCore
import CPUPeekKit
import ProcessPeekKit
import UpdatePeekKit
import RemoteCrypto
import RemoteProtocol
@testable import RemoteAgent

/// `updates.snapshot`: UpdatePeek for MacPeek Remote, a read any console may make.
final class UpdatesAgentTests: XCTestCase {
    private struct Unreadable: Error {}

    private actor Refreshes {
        private(set) var values: [Bool] = []
        func add(_ value: Bool) { values.append(value) }
    }

    private static let snapshot = UpdatesSnapshot(
        operatingSystem: OperatingSystemInfo(major: 15, minor: 1, patch: 0, build: "24B83"),
        macOS: .known(MacOSUpdateReport(updates: [MacOSUpdate(name: "Safari", version: "18.2", isRecommended: true, label: "Safari18.2")],
                                        source: .softwareUpdateTool, checkedAt: Date(timeIntervalSince1970: 10))),
        homebrew: .checked(PackageReport(packages: [OutdatedPackage(name: "wget", kind: .formula, installedVersions: ["1.24"], currentVersion: "1.25")],
                                         checkedAt: Date(timeIntervalSince1970: 10))),
        npm: .notInstalled, checkedAt: Date(timeIntervalSince1970: 10))

    private func handler(_ refreshes: Refreshes) -> RequestHandler {
        var readers = AgentReaders(
            device: { DeviceInfo(computerName: "Studio", localHostName: "studio", modelIdentifier: nil, macOSVersion: "15.1", bootTime: nil) },
            cpuTopology: { CPUTopology(chip: "M2", logicalCores: 8, groups: []) },
            cpuSnapshot: { throw Unreadable() }, memory: { throw Unreadable() }, processUsage: { throw Unreadable() },
            volumes: { throw Unreadable() }, networkCounters: { throw Unreadable() }, networkSnapshot: { throw Unreadable() },
            ports: { [] }, processes: { ProcessSnapshot(entries: []) }, sleep: { throw Unreadable() })
        readers.updates = { refresh in
            await refreshes.add(refresh)
            return Self.snapshot
        }
        let actions = AgentActions(freePort: { _, _ in .terminated }, quitProcess: { _, _ in .terminated })
        return RequestHandler(readers: readers, actions: actions, agentVersion: "2.3.0")
    }

    private func console(_ role: ConsoleRole) -> PairedConsole {
        PairedConsole(identity: DeviceIdentity(name: "Laptop").publicIdentity, role: role, pairedAt: Date())
    }

    func testAViewerReadsUpdatesAndCanAskForAFreshCheck() async throws {
        let refreshes = Refreshes()
        let handler = handler(refreshes)
        let settings = RemoteSettings()
        let capabilities = try await handler.handle(.request(.capabilities), from: console(.viewOnly), settings: settings)
            .response.body(Capabilities.self)
        XCTAssertTrue(capabilities.operations.contains(.updates))
        XCTAssertFalse(Operation.updates.isAction)

        let plain = try await handler.handle(.request(.updates), from: console(.viewOnly), settings: settings).response.body(UpdatesSnapshot.self)
        XCTAssertEqual(plain, Self.snapshot)
        let fresh = try await handler.handle(try .request(.updates, body: UpdatesRequest(refresh: true)), from: console(.viewOnly),
                                             settings: settings).response.body(UpdatesSnapshot.self)
        XCTAssertEqual(fresh.count, 2)
        let asked = await refreshes.values
        XCTAssertEqual(asked, [false, true])
    }

    func testAnOlderAgentSaysItCantReport() async throws {
        let readers = AgentReaders(
            device: { DeviceInfo(computerName: "Studio", localHostName: "studio", modelIdentifier: nil, macOSVersion: "15.1", bootTime: nil) },
            cpuTopology: { CPUTopology(chip: "M2", logicalCores: 8, groups: []) },
            cpuSnapshot: { throw Unreadable() }, memory: { throw Unreadable() }, processUsage: { throw Unreadable() },
            volumes: { throw Unreadable() }, networkCounters: { throw Unreadable() }, networkSnapshot: { throw Unreadable() },
            ports: { [] }, processes: { ProcessSnapshot(entries: []) }, sleep: { throw Unreadable() })
        let handler = RequestHandler(readers: readers, actions: AgentActions(freePort: { _, _ in .terminated }, quitProcess: { _, _ in .terminated }),
                                     agentVersion: "2.3.0")
        let response = await handler.handle(.request(.updates), from: console(.viewOnly), settings: RemoteSettings()).response
        XCTAssertEqual(response.kind, .error)
    }
}
