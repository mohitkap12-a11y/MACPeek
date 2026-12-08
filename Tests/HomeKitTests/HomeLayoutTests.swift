import XCTest
import PeekKit
@testable import HomeKit

final class HomeLayoutTests: XCTestCase {
    private func assertValid(_ layout: HomeLayout, file: StaticString = #filePath, line: UInt = #line) {
        for item in layout.items {
            XCTAssertTrue(item.column >= 0 && item.column + item.size.columns <= HomeLayout.columns && item.row >= 0, "\(item)", file: file, line: line)
            for other in layout.items where other.id != item.id {
                XCTAssertFalse(item.overlaps(other), "\(item.id) overlaps \(other.id)", file: file, line: line)
            }
        }
    }

    private func positions(_ layout: HomeLayout) -> [String: [Int]] {
        Dictionary(uniqueKeysWithValues: layout.items.map { ($0.id, [$0.column, $0.row]) })
    }

    func testStandardLayout() {
        let layout = HomeLayout.standard
        assertValid(layout)
        XCTAssertEqual(positions(layout), [
            "default-cpu": [0, 0], "default-memory": [1, 0], "default-gpu": [2, 0], "default-disk": [3, 0],
            "default-ports": [0, 1], "default-network": [2, 1], "default-sensors": [2, 2], "default-history": [0, 3],
        ])
        XCTAssertEqual(layout.rowCount, 4)
        for item in layout.items {
            let widget = BuiltinPeeks.manifest(for: item.peek)?.widgets.first { $0.id == item.widget }
            XCTAssertNotNil(widget, item.id)
            XCTAssertTrue(widget?.sizes.contains(item.size) ?? false, item.id)
        }
    }

    func testAddFillsHolesFirst() {
        var layout = HomeLayout()
        layout.add(peek: "a", widget: "w", size: .m, id: "a")
        layout.add(peek: "b", widget: "w", size: .l, id: "b")
        layout.add(peek: "c", widget: "w", size: .s, id: "c")
        layout.add(peek: "d", widget: "w", size: .w, id: "d")
        XCTAssertEqual(positions(layout), ["a": [0, 0], "b": [2, 0], "c": [0, 1], "d": [0, 2]])
        assertValid(layout)
    }

    func testRemoveCompactsUpward() {
        var layout = HomeLayout.standard
        layout.remove("default-ports")
        assertValid(layout)
        XCTAssertEqual(layout.item("default-history")?.row, 3, "sensors still holds row 2")
        XCTAssertEqual(layout.item("default-network")?.row, 1)
    }

    func testMovePushesNeighboursDown() {
        var layout = HomeLayout.standard
        layout.move("default-history", toColumn: 0, row: 0)
        assertValid(layout)
        XCTAssertEqual(layout.item("default-history")?.row, 0)
        XCTAssertEqual(layout.item("default-cpu")?.row, 1)
        XCTAssertEqual(layout.item("default-ports")?.row, 2)
    }

    func testMoveClampsToTheGrid() {
        var layout = HomeLayout.standard
        layout.move("default-ports", toColumn: 9, row: -4)
        assertValid(layout)
        XCTAssertEqual(layout.item("default-ports")?.column, 2)
        XCTAssertEqual(layout.item("default-ports")?.row, 0)
    }

    func testResizeGrowsInPlace() {
        var layout = HomeLayout.standard
        layout.resize("default-network", to: .l)
        assertValid(layout)
        XCTAssertEqual(layout.item("default-network")?.size, .l)
        XCTAssertEqual(layout.item("default-network")?.column, 2)
        XCTAssertEqual(layout.item("default-sensors")?.row, 3)
        layout.resize("default-disk", to: .xl)
        assertValid(layout)
        XCTAssertEqual(layout.item("default-disk")?.column, 0)
    }

    func testShiftAndArrange() {
        var layout = HomeLayout.standard
        layout.shift("default-disk", by: -3)
        assertValid(layout)
        XCTAssertEqual(layout.readingOrder.first?.id, "default-disk")
        layout.arrange(["default-history"])
        assertValid(layout)
        XCTAssertEqual(layout.readingOrder.first?.id, "default-history")
        XCTAssertEqual(layout.items.count, 8)
    }

    func testDecodingRepairsOverlapsAndPrunes() throws {
        let json = """
        {"items": [
          {"id": "a", "peek": "cpupeek", "widget": "usage", "size": "l", "column": 3, "row": 0},
          {"id": "b", "peek": "memorypeek", "widget": "pressure", "size": "m", "column": 0, "row": 0},
          {"id": "c", "peek": "gone", "widget": "x", "size": "s", "column": 0, "row": 5}
        ]}
        """
        var layout = try JSONDecoder().decode(HomeLayout.self, from: Data(json.utf8))
        assertValid(layout)
        XCTAssertEqual(layout.item("a")?.column, 2, "clamped onto the grid")
        XCTAssertEqual(layout.item("c")?.row, 1, "compacted up")
        layout.prune(available: Dictionary(uniqueKeysWithValues: BuiltinPeeks.all.map { ($0.id, $0.widgets) }))
        XCTAssertNil(layout.item("c"))
        XCTAssertEqual(layout.items.count, 2)
        assertValid(layout)
    }

    func testPruneFitsUnsupportedSizes() {
        var layout = HomeLayout()
        layout.add(peek: "p", widget: "w", size: .xl, id: "x")
        layout.prune(available: ["p": [.init(id: "w", title: "W", sizes: [.s, .m])]])
        XCTAssertEqual(layout.item("x")?.size, .m)
    }

    func testRandomEditsStayValid() {
        var generator = SystemRandomNumberGenerator()
        var layout = HomeLayout.standard
        for step in 0..<400 {
            let ids = layout.items.map(\.id)
            switch Int.random(in: 0..<5, using: &generator) {
            case 0: layout.add(peek: "p", widget: "w", size: WidgetSize.allCases.randomElement()!)
            case 1: if let id = ids.randomElement(), ids.count > 3 { layout.remove(id) }
            case 2: if let id = ids.randomElement() { layout.move(id, toColumn: Int.random(in: -1...4), row: Int.random(in: -1...8)) }
            case 3: if let id = ids.randomElement() { layout.resize(id, to: WidgetSize.allCases.randomElement()!) }
            default: if let id = ids.randomElement() { layout.shift(id, by: Int.random(in: -3...3)) }
            }
            assertValid(layout)
            if step % 50 == 0 {
                XCTAssertEqual(try JSONDecoder().decode(HomeLayout.self, from: JSONEncoder().encode(layout)).items.count, layout.items.count)
            }
        }
    }

    func testStore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString).json")
        let store = HomeStore(url: url)
        XCTAssertEqual(store.load(), .standard)
        try store.update { $0.remove("default-gpu") }
        XCTAssertNil(store.load().item("default-gpu"))
        try store.reset()
        XCTAssertNotNil(store.load().item("default-gpu"))
    }
}
