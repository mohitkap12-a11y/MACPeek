import Foundation
import PeekKit
import ControlKit
import HomeKit

/// Lets agents see and arrange Home: "put the ports widget at the top", "add my Brew peek".
public struct HomeToolProvider: ToolProvider {
    let store: HomeStore
    /// Peeks that are on (built-in and approved third-party) with their widgets.
    let catalog: @Sendable () async -> [PeekManifest]
    /// Called after every change so the app redraws.
    let onChange: @Sendable (HomeLayout) -> Void

    public init(store: HomeStore, catalog: @escaping @Sendable () async -> [PeekManifest], onChange: @escaping @Sendable (HomeLayout) -> Void) {
        self.store = store
        self.catalog = catalog
        self.onChange = onChange
    }

    private static let sizes: JSONValue = ["type": "string", "enum": ["s", "m", "l", "w", "xl"],
                                           "description": "s 1×1, m 2×1, l 2×2, w 4×1, xl 4×2 on a 4-column grid."]

    public func tools() async -> [ControlTool] {
        let group = ToolGroup.settings
        return [
            ControlTool(name: "home_get", description: "MacPeek's Home layout (widgets with id, peek, size, column, row) and every widget that can be added.",
                        group: .read, peek: BuiltinPeeks.systemID),
            ControlTool(name: "home_add", description: "Add a widget to Home (first free spot). Use home_get for peek and widget ids.",
                        inputSchema: ["type": "object", "properties": ["peek": ["type": "string"], "widget": ["type": "string"], "size": Self.sizes],
                                      "required": ["peek", "widget"]], group: group, peek: BuiltinPeeks.systemID),
            ControlTool(name: "home_remove", description: "Remove a widget from Home by its item id.",
                        inputSchema: ["type": "object", "properties": ["id": ["type": "string"]], "required": ["id"]], group: group, peek: BuiltinPeeks.systemID),
            ControlTool(name: "home_move", description: "Move a widget to a column (0–3) and row (0 is the top). Widgets in the way move down.",
                        inputSchema: ["type": "object", "properties": ["id": ["type": "string"], "column": ["type": "integer"], "row": ["type": "integer"]],
                                      "required": ["id", "column", "row"]], group: group, peek: BuiltinPeeks.systemID),
            ControlTool(name: "home_resize", description: "Change a widget's size (only sizes its widget supports).",
                        inputSchema: ["type": "object", "properties": ["id": ["type": "string"], "size": Self.sizes], "required": ["id", "size"]],
                        group: group, peek: BuiltinPeeks.systemID),
            ControlTool(name: "home_reset", description: "Put Home back to MacPeek's standard layout.", group: group, peek: BuiltinPeeks.systemID),
        ]
    }

    public func call(_ name: String, arguments: JSONValue) async throws -> ToolOutput {
        let peeks = await catalog()
        let widgets = Dictionary(peeks.map { ($0.id, $0.widgets) }, uniquingKeysWith: { first, _ in first })
        func widget(peek: String, widget: String) throws -> PeekManifest.Widget {
            guard let list = widgets[peek] else { throw ToolError("No peek \(peek) is on. Call home_get to see what can be added.") }
            guard let found = list.first(where: { $0.id == widget }) else {
                throw ToolError("\(peek) has no widget \(widget). It has: \(list.map(\.id).joined(separator: ", ")).")
            }
            return found
        }
        func size(_ value: JSONValue?, for found: PeekManifest.Widget) throws -> WidgetSize? {
            guard let raw = value?.stringValue else { return nil }
            guard let size = WidgetSize(rawValue: raw) else { throw ToolError("Size must be s, m, l, w or xl.") }
            guard found.sizes.contains(size) else {
                throw ToolError("\(found.title) comes in \(found.sizes.map(\.rawValue).joined(separator: ", ")), not \(raw).")
            }
            return size
        }
        func item(_ layout: HomeLayout) throws -> HomeItem {
            guard let id = arguments["id"]?.stringValue else { throw ToolError.missing("id") }
            guard let item = layout.item(id) else { throw ToolError("No widget with id \(id) on Home. Call home_get.") }
            return item
        }

        var layout = store.load()
        let text: String
        switch name {
        case "home_get":
            return ToolOutput(text: "\(layout.items.count) widgets on Home.", data: describe(layout, peeks: peeks))
        case "home_add":
            guard let peek = arguments["peek"]?.stringValue else { throw ToolError.missing("peek") }
            guard let widgetID = arguments["widget"]?.stringValue else { throw ToolError.missing("widget") }
            let found = try widget(peek: peek, widget: widgetID)
            let id = layout.add(peek: peek, widget: widgetID, size: try size(arguments["size"], for: found) ?? found.defaultSize)
            text = "Added \(found.title) (id \(id))."
        case "home_remove":
            let removed = try item(layout)
            layout.remove(removed.id)
            text = "Removed \(removed.widget) from Home."
        case "home_move":
            let moved = try item(layout)
            guard let column = arguments["column"]?.intValue, let row = arguments["row"]?.intValue else { throw ToolError.missing("column and row") }
            layout.move(moved.id, toColumn: column, row: row)
            text = "Moved \(moved.widget)."
        case "home_resize":
            let resized = try item(layout)
            let found = try widget(peek: resized.peek, widget: resized.widget)
            guard let newSize = try size(arguments["size"], for: found) else { throw ToolError.missing("size") }
            layout.resize(resized.id, to: newSize)
            text = "\(found.title) is now \(newSize.title.lowercased())."
        case "home_reset":
            layout = .standard
            text = "Home is back to the standard layout."
        default:
            throw ToolError("Unknown tool \(name).")
        }
        try store.save(layout)
        onChange(layout)
        return ToolOutput(text: text, data: describe(layout, peeks: peeks))
    }

    func describe(_ layout: HomeLayout, peeks: [PeekManifest]) -> JSONValue {
        let items: [JSONValue] = layout.readingOrder.map { item in
            ["id": .string(item.id), "peek": .string(item.peek), "widget": .string(item.widget), "size": .string(item.size.rawValue),
             "column": .number(Double(item.column)), "row": .number(Double(item.row))]
        }
        let available: [JSONValue] = peeks.flatMap { peek in
            peek.widgets.map { widget in
                ["peek": .string(peek.id), "peekName": .string(peek.name), "widget": .string(widget.id), "title": .string(widget.title),
                 "sizes": .array(widget.sizes.map { .string($0.rawValue) }), "onHome": .bool(layout.contains(peek: peek.id, widget: widget.id))]
            }
        }
        return ["columns": .number(Double(HomeLayout.columns)), "items": .array(items), "available": .array(available)]
    }
}
