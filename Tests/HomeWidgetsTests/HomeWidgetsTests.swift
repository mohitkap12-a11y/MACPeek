import XCTest
import MacPeekCore
import CPUPeekKit
import PortPeekKit
import ProcessPeekKit
import PeekKit
import RemoteAgent
@testable import HomeWidgets

private struct Unreadable: Error {}

final class HomeWidgetsTests: XCTestCase {
    private let readers = AgentReaders(
        device: { DeviceInfo(computerName: "Studio", localHostName: "studio", modelIdentifier: "Mac14,13", macOSVersion: "15.1",
                             bootTime: Date().addingTimeInterval(-90_000)) },
        cpuTopology: { CPUTopology(chip: "M2", logicalCores: 2, groups: []) },
        cpuSnapshot: {
            let seconds = UInt32(UInt64(Date().timeIntervalSince1970 * 10) % 1_000_000)
            return CPUSnapshot(cores: [CoreTicks(user: seconds, system: seconds / 2, idle: seconds * 2, nice: 0),
                                       CoreTicks(user: seconds, system: 0, idle: seconds, nice: 0)],
                               loadAverage: [1.5, 1, 1], thermal: nil)
        },
        memory: { throw Unreadable() }, processUsage: { throw Unreadable() }, volumes: { throw Unreadable() },
        networkCounters: { throw Unreadable() }, networkSnapshot: { throw Unreadable() },
        ports: { [PortInfo(port: 3000, protocolType: .tcp, address: "*", processName: "node", pid: 4242)] },
        processes: { ProcessSnapshot(entries: [ProcessEntry(pid: 4242, ppid: 1, uid: 501, user: "me", state: "S", startTime: nil, elapsed: "1:00",
                                                            cpuPercent: 91, residentKB: 1024, executable: "node")]) },
        sleep: { throw Unreadable() })

    func testEveryBuiltinWidgetRendersAtEverySize() async {
        let renderer = BuiltinWidgetRenderer(readers: readers)
        for manifest in BuiltinPeeks.all {
            for widget in manifest.widgets {
                for size in widget.sizes {
                    let cards = await renderer.render(peek: manifest.id, widget: widget.id, size: size)
                    XCTAssertFalse(cards.isEmpty, "\(manifest.id)/\(widget.id)/\(size)")
                    XCTAssertFalse(cards.contains { $0.plainText.contains("not a built-in widget") }, "\(manifest.id)/\(widget.id)")
                    for tool in cards.flatMap(\.referencedTools) {
                        XCTAssertTrue(BuiltinPeeks.tools.contains { $0.tool.name == tool }, "\(manifest.id)/\(widget.id) names \(tool)")
                    }
                }
            }
        }
    }

    func testPortsAndCPU() async throws {
        let renderer = BuiltinWidgetRenderer(readers: readers)
        let ports = await renderer.render(peek: "portpeek", widget: "listening", size: .m)
        guard case .list(let list) = ports.first else { return XCTFail("\(ports)") }
        XCTAssertEqual(list.items.first?.title, ":3000")
        XCTAssertEqual(list.items.first?.actionArguments, ["port": 3000])

        _ = await renderer.render(peek: "cpupeek", widget: "usage", size: .s)
        try await Task.sleep(nanoseconds: 150_000_000)
        let second = await renderer.render(peek: "cpupeek", widget: "usage", size: .s)
        guard case .gauge(let gauge) = second.first else { return XCTFail("\(second)") }
        XCTAssertNotEqual(gauge.label, "–")

        let unreadable = await renderer.render(peek: "memorypeek", widget: "pressure", size: .s)
        guard case .notice = unreadable.first else { return XCTFail("\(unreadable)") }
    }
}
