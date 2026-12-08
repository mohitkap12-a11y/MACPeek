import Foundation
import PeekKit

/// One widget on Home.
public struct HomeItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    /// The peek that draws it (`BuiltinPeeks` id or a third-party id).
    public var peek: String
    /// The widget id from the peek's manifest.
    public var widget: String
    public var size: WidgetSize
    public var column: Int
    public var row: Int

    public init(id: String = UUID().uuidString, peek: String, widget: String, size: WidgetSize, column: Int = 0, row: Int = 0) {
        self.id = id; self.peek = peek; self.widget = widget; self.size = size; self.column = column; self.row = row
    }

    public var columns: Range<Int> { column..<(column + size.columns) }
    public var rows: Range<Int> { row..<(row + size.rows) }

    public func overlaps(_ other: HomeItem) -> Bool {
        columns.overlaps(other.columns) && rows.overlaps(other.rows)
    }
}

/// The Home screen: widgets on a 4-column snap grid that grows downward. Every change keeps the grid valid (no
/// overlaps, nothing off the edge) and packs widgets upward, so there are no holes the person did not leave.
public struct HomeLayout: Codable, Equatable, Sendable {
    public static let columns = 4
    public static let currentSchema = 1

    public var schema: Int
    public private(set) var items: [HomeItem]

    public init(items: [HomeItem] = []) {
        schema = Self.currentSchema
        self.items = []
        for item in items { place(item) }
        compact()
    }

    private enum CodingKeys: String, CodingKey { case schema, items }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let items = try container.decodeIfPresent([HomeItem].self, forKey: .items) ?? []
        self.init(items: items)
    }

    /// Rows in use.
    public var rowCount: Int { items.map { $0.row + $0.size.rows }.max() ?? 0 }

    /// Items in reading order (top to bottom, left to right): the order VoiceOver and the keyboard use.
    public var readingOrder: [HomeItem] {
        items.sorted { ($0.row, $0.column) < ($1.row, $1.column) }
    }

    public func item(_ id: String) -> HomeItem? { items.first { $0.id == id } }

    public func contains(peek: String, widget: String) -> Bool { items.contains { $0.peek == peek && $0.widget == widget } }

    // MARK: Changes

    /// Adds a widget in the first free spot that fits, scanning from the top. Returns its id.
    @discardableResult
    public mutating func add(peek: String, widget: String, size: WidgetSize, id: String = UUID().uuidString) -> String {
        var item = HomeItem(id: id, peek: peek, widget: widget, size: size)
        let spot = firstFreeSpot(for: size, ignoring: nil)
        item.column = spot.column
        item.row = spot.row
        items.append(item)
        compact()
        return id
    }

    public mutating func remove(_ id: String) {
        items.removeAll { $0.id == id }
        compact()
    }

    /// Drops the item at `column`, `row` (clamped to the grid). Widgets it lands on move down to make room.
    public mutating func move(_ id: String, toColumn column: Int, row: Int) {
        guard var item = item(id) else { return }
        item.column = Self.clampColumn(column, size: item.size)
        item.row = max(0, row)
        items.removeAll { $0.id == id }
        insertPushingDown(item)
        compact()
    }

    /// Changes a widget's size where it stands (shifted left if it would run off the edge). Neighbours move down.
    public mutating func resize(_ id: String, to size: WidgetSize) {
        guard var item = item(id), item.size != size else { return }
        item.size = size
        item.column = Self.clampColumn(item.column, size: size)
        items.removeAll { $0.id == id }
        insertPushingDown(item)
        compact()
    }

    /// Moves a widget one step earlier or later in reading order and repacks (keyboard, VoiceOver and MCP use this).
    public mutating func shift(_ id: String, by offset: Int) {
        var order = readingOrder
        guard let index = order.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + offset, 0), order.count - 1)
        guard target != index else { return }
        let item = order.remove(at: index)
        order.insert(item, at: target)
        arrange(order.map(\.id))
    }

    /// Repacks every widget in the given order (ids not listed keep their relative order after the listed ones).
    public mutating func arrange(_ ids: [String]) {
        let listed = ids.compactMap { id in items.first { $0.id == id } }
        let rest = readingOrder.filter { !ids.contains($0.id) }
        items = []
        for var item in listed + rest {
            let spot = firstFreeSpot(for: item.size, ignoring: nil)
            item.column = spot.column
            item.row = spot.row
            items.append(item)
        }
    }

    /// Removes widgets whose peek or widget is gone, and fits each to a size its widget still supports.
    public mutating func prune(available: [String: [PeekManifest.Widget]]) {
        var changed = false
        items = items.compactMap { item in
            guard let widget = available[item.peek]?.first(where: { $0.id == item.widget }), !widget.sizes.isEmpty else {
                changed = true
                return nil
            }
            guard !widget.sizes.contains(item.size) else { return item }
            var item = item
            item.size = widget.sizes.min { abs($0.columns * $0.rows - item.size.columns * item.size.rows) < abs($1.columns * $1.rows - item.size.columns * item.size.rows) }!
            item.column = Self.clampColumn(item.column, size: item.size)
            changed = true
            return item
        }
        if changed { self = HomeLayout(items: readingOrder) }
    }

    // MARK: Engine

    static func clampColumn(_ column: Int, size: WidgetSize) -> Int {
        min(max(column, 0), columns - size.columns)
    }

    /// Whether `item` fits at its position without overlapping anything except `ignoring`.
    public func isFree(_ item: HomeItem, ignoring: String? = nil) -> Bool {
        item.column >= 0 && item.column + item.size.columns <= Self.columns && item.row >= 0
            && !items.contains { $0.id != ignoring && $0.id != item.id && $0.overlaps(item) }
    }

    func firstFreeSpot(for size: WidgetSize, ignoring: String?) -> (column: Int, row: Int) {
        var row = 0
        while true {
            for column in 0...(Self.columns - size.columns) {
                let probe = HomeItem(id: "probe-\(UUID().uuidString)", peek: "", widget: "", size: size, column: column, row: row)
                if isFree(probe, ignoring: ignoring) { return (column, row) }
            }
            row += 1
        }
    }

    /// Places `item` where it says, then pushes every widget it overlaps (and what those then overlap) down.
    private mutating func insertPushingDown(_ item: HomeItem) {
        items.append(item)
        var queue = [item.id]
        while let id = queue.first {
            queue.removeFirst()
            guard let mover = self.item(id) else { continue }
            for index in items.indices where items[index].id != mover.id && items[index].overlaps(mover) {
                items[index].row = mover.row + mover.size.rows
                queue.append(items[index].id)
            }
        }
    }

    /// Places an item from storage: where it says if free and on the grid, otherwise in the first free spot.
    private mutating func place(_ item: HomeItem) {
        guard !items.contains(where: { $0.id == item.id }) else { return }
        var item = item
        item.column = Self.clampColumn(item.column, size: item.size)
        item.row = max(0, item.row)
        if !isFree(item) {
            let spot = firstFreeSpot(for: item.size, ignoring: nil)
            item.column = spot.column
            item.row = spot.row
        }
        items.append(item)
    }

    /// Moves every widget up as far as it can go, top rows first.
    public mutating func compact() {
        let order = readingOrder.map(\.id)
        for id in order {
            guard let index = items.firstIndex(where: { $0.id == id }) else { continue }
            while items[index].row > 0 {
                var probe = items[index]
                probe.row -= 1
                guard isFree(probe, ignoring: probe.id) else { break }
                items[index].row -= 1
            }
        }
    }

    // MARK: Default

    /// What a new install shows: the four rings, ports, network, sensors and the history strip.
    public static var standard: HomeLayout {
        var layout = HomeLayout()
        layout.add(peek: "cpupeek", widget: "usage", size: .s, id: "default-cpu")
        layout.add(peek: "memorypeek", widget: "pressure", size: .s, id: "default-memory")
        layout.add(peek: "gpupeek", widget: "usage", size: .s, id: "default-gpu")
        layout.add(peek: "diskpeek", widget: "volumes", size: .s, id: "default-disk")
        layout.add(peek: "portpeek", widget: "listening", size: .l, id: "default-ports")
        layout.add(peek: "netpeek", widget: "throughput", size: .m, id: "default-network")
        layout.add(peek: BuiltinPeeks.systemID, widget: "sensors", size: .m, id: "default-sensors")
        layout.add(peek: BuiltinPeeks.systemID, widget: "history", size: .w, id: "default-history")
        return layout
    }
}

/// Saves Home to `~/Library/Application Support/MacPeek/home.json`.
public final class HomeStore: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()

    public init(url: URL = HomeStore.defaultURL) { self.url = url }

    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("MacPeek/home.json")
    }

    /// The saved layout, or the standard one when nothing was saved (or the file is unreadable).
    public func load() -> HomeLayout {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url), let layout = try? JSONDecoder().decode(HomeLayout.self, from: data) else {
            return .standard
        }
        return layout
    }

    public func save(_ layout: HomeLayout) throws {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(layout).write(to: url, options: .atomic)
    }

    /// Loads, changes and saves in one step.
    @discardableResult
    public func update(_ change: (inout HomeLayout) -> Void) throws -> HomeLayout {
        var layout = load()
        change(&layout)
        try save(layout)
        return layout
    }

    public func reset() throws { try save(.standard) }
}
