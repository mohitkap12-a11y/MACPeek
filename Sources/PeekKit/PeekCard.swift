import Foundation

/// How a value should be coloured. Themes map each tone to their own colours (and colour-blind-safe pairs).
public enum PeekTone: String, Codable, CaseIterable, Sendable {
    case neutral, accent, good, warn, bad
}

/// One block of a peek's UI. Peeks never draw: they return cards and MacPeek renders them natively in every theme,
/// size and colour mode. Encoded as `{"type": "stat", ...}`.
public enum PeekCard: Codable, Equatable, Sendable {
    case stat(Stat)
    case gauge(Gauge)
    case list(List)
    case table(Table)
    case chart(Chart)
    case keyValue(KeyValue)
    case text(Text)
    case actions(Actions)
    case notice(Notice)

    public struct Stat: Codable, Equatable, Sendable {
        public var title: String
        public var value: String
        public var unit: String?
        public var detail: String?
        public var tone: PeekTone?
        public var icon: String?
        public init(title: String, value: String, unit: String? = nil, detail: String? = nil, tone: PeekTone? = nil, icon: String? = nil) {
            self.title = title; self.value = value; self.unit = unit; self.detail = detail; self.tone = tone; self.icon = icon
        }
    }

    public struct Gauge: Codable, Equatable, Sendable {
        public var title: String
        /// 0...1.
        public var value: Double
        public var label: String?
        public var detail: String?
        public var tone: PeekTone?
        public init(title: String, value: Double, label: String? = nil, detail: String? = nil, tone: PeekTone? = nil) {
            self.title = title; self.value = value; self.label = label; self.detail = detail; self.tone = tone
        }
        public var clampedValue: Double { value.isFinite ? min(max(value, 0), 1) : 0 }
    }

    public struct List: Codable, Equatable, Sendable {
        public var title: String?
        public var items: [Item]
        public var emptyText: String?
        public struct Item: Codable, Equatable, Sendable, Identifiable {
            public var id: String
            public var title: String
            public var subtitle: String?
            public var trailing: String?
            public var icon: String?
            public var tone: PeekTone?
            /// A tool name run when the item's button is pressed, with `arguments` (default `{"id": item.id}`).
            public var action: String?
            public var actionTitle: String?
            public var arguments: JSONValue?
            /// 0...1: draws a thin bar under the row (disk use, battery…).
            public var progress: Double?
            public init(id: String, title: String, subtitle: String? = nil, trailing: String? = nil, icon: String? = nil,
                        tone: PeekTone? = nil, action: String? = nil, actionTitle: String? = nil, arguments: JSONValue? = nil,
                        progress: Double? = nil) {
                self.id = id; self.title = title; self.subtitle = subtitle; self.trailing = trailing; self.icon = icon
                self.tone = tone; self.action = action; self.actionTitle = actionTitle; self.arguments = arguments; self.progress = progress
            }
            /// What the action runs with.
            public var actionArguments: JSONValue { arguments ?? ["id": .string(id)] }
        }
        public init(title: String? = nil, items: [Item], emptyText: String? = nil) {
            self.title = title; self.items = items; self.emptyText = emptyText
        }
    }

    public struct Table: Codable, Equatable, Sendable {
        public var title: String?
        public var columns: [String]
        public var rows: [[String]]
        public init(title: String? = nil, columns: [String], rows: [[String]]) {
            self.title = title; self.columns = columns; self.rows = rows
        }
    }

    public struct Chart: Codable, Equatable, Sendable {
        public enum Style: String, Codable, Sendable { case line, area, bar }
        public struct Series: Codable, Equatable, Sendable {
            public var name: String
            public var values: [Double]
            public var tone: PeekTone?
            public init(name: String, values: [Double], tone: PeekTone? = nil) { self.name = name; self.values = values; self.tone = tone }
        }
        public var title: String?
        public var series: [Series]
        public var unit: String?
        public var style: Style?
        /// Fixed y range; nil scales to the data.
        public var maximum: Double?
        public init(title: String? = nil, series: [Series], unit: String? = nil, style: Style? = nil, maximum: Double? = nil) {
            self.title = title; self.series = series; self.unit = unit; self.style = style; self.maximum = maximum
        }
    }

    public struct KeyValue: Codable, Equatable, Sendable {
        public struct Pair: Codable, Equatable, Sendable {
            public var key: String
            public var value: String
            public var copyable: Bool?
            public init(key: String, value: String, copyable: Bool? = nil) { self.key = key; self.value = value; self.copyable = copyable }
        }
        public var title: String?
        public var pairs: [Pair]
        public init(title: String? = nil, pairs: [Pair]) { self.title = title; self.pairs = pairs }
    }

    public struct Text: Codable, Equatable, Sendable {
        public enum Style: String, Codable, Sendable { case body, caption, mono, headline }
        public var text: String
        public var style: Style?
        public init(text: String, style: Style? = nil) { self.text = text; self.style = style }
    }

    public struct Actions: Codable, Equatable, Sendable {
        public struct Button: Codable, Equatable, Sendable, Identifiable {
            /// The tool to run.
            public var id: String
            public var title: String
            public var icon: String?
            public var arguments: JSONValue?
            public init(id: String, title: String, icon: String? = nil, arguments: JSONValue? = nil) {
                self.id = id; self.title = title; self.icon = icon; self.arguments = arguments
            }
        }
        public var buttons: [Button]
        public init(buttons: [Button]) { self.buttons = buttons }
    }

    public struct Notice: Codable, Equatable, Sendable {
        public var text: String
        public var tone: PeekTone?
        public init(text: String, tone: PeekTone? = nil) { self.text = text; self.tone = tone }
    }

    private enum Kind: String, Codable {
        case stat, gauge, list, table, chart, keyValue, text, actions, notice
    }

    private enum TypeKey: String, CodingKey { case type }

    public init(from decoder: Decoder) throws {
        let kind = try decoder.container(keyedBy: TypeKey.self).decode(Kind.self, forKey: .type)
        switch kind {
        case .stat: self = .stat(try Stat(from: decoder))
        case .gauge: self = .gauge(try Gauge(from: decoder))
        case .list: self = .list(try List(from: decoder))
        case .table: self = .table(try Table(from: decoder))
        case .chart: self = .chart(try Chart(from: decoder))
        case .keyValue: self = .keyValue(try KeyValue(from: decoder))
        case .text: self = .text(try Text(from: decoder))
        case .actions: self = .actions(try Actions(from: decoder))
        case .notice: self = .notice(try Notice(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: TypeKey.self)
        switch self {
        case .stat(let card): try container.encode(Kind.stat, forKey: .type); try card.encode(to: encoder)
        case .gauge(let card): try container.encode(Kind.gauge, forKey: .type); try card.encode(to: encoder)
        case .list(let card): try container.encode(Kind.list, forKey: .type); try card.encode(to: encoder)
        case .table(let card): try container.encode(Kind.table, forKey: .type); try card.encode(to: encoder)
        case .chart(let card): try container.encode(Kind.chart, forKey: .type); try card.encode(to: encoder)
        case .keyValue(let card): try container.encode(Kind.keyValue, forKey: .type); try card.encode(to: encoder)
        case .text(let card): try container.encode(Kind.text, forKey: .type); try card.encode(to: encoder)
        case .actions(let card): try container.encode(Kind.actions, forKey: .type); try card.encode(to: encoder)
        case .notice(let card): try container.encode(Kind.notice, forKey: .type); try card.encode(to: encoder)
        }
    }

    /// Tool names this card can trigger (validated against the manifest).
    public var referencedTools: [String] {
        switch self {
        case .list(let list): return list.items.compactMap(\.action)
        case .actions(let actions): return actions.buttons.map(\.id)
        default: return []
        }
    }

    /// Short plain text for logs, accessibility and the CLI.
    public var plainText: String {
        switch self {
        case .stat(let card): return "\(card.title): \(card.value)\(card.unit.map { " \($0)" } ?? "")"
        case .gauge(let card): return "\(card.title): \(card.label ?? "\(Int((card.clampedValue * 100).rounded()))%")"
        case .list(let card):
            let lines = card.items.map { "• \($0.title)\($0.trailing.map { "  \($0)" } ?? "")" }
            return ([card.title].compactMap { $0 } + (lines.isEmpty ? [card.emptyText ?? "Nothing to show"] : lines)).joined(separator: "\n")
        case .table(let card):
            return ([card.title].compactMap { $0 } + [card.columns.joined(separator: " | ")] + card.rows.map { $0.joined(separator: " | ") })
                .joined(separator: "\n")
        case .chart(let card):
            return "\(card.title ?? "Chart"): " + card.series.map { "\($0.name) \($0.values.last.map { String(format: "%.1f", $0) } ?? "–")" }
                .joined(separator: ", ")
        case .keyValue(let card):
            return ([card.title].compactMap { $0 } + card.pairs.map { "\($0.key): \($0.value)" }).joined(separator: "\n")
        case .text(let card): return card.text
        case .actions(let card): return "Actions: " + card.buttons.map(\.title).joined(separator: ", ")
        case .notice(let card): return card.text
        }
    }
}
