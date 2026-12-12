import Foundation

/// How the menu-bar item looks: layout of each reading, an optional small meter, colours, type, separators, spacing
/// and the icon. Saved as one JSON value; every field falls back to its default, so a style saved by an older MacPeek
/// still loads.
public struct MenuBarStyle: Codable, Equatable, Sendable {
    /// The overall look, chosen first. Native, Accent and Traffic draw the readings as text with optional meters and use
    /// the finer options below; Capsule, Glow and Terminal have a drawing of their own; Quiet shows the icon alone until a
    /// reading needs attention.
    public enum Look: String, CaseIterable, Codable, Sendable, Identifiable {
        case native, accent, capsule, glow, terminal, traffic, quiet

        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
        public var detail: String {
            switch self {
            case .native: return "Tints with the menu bar, like Apple’s own icons."
            case .accent: return "Charts in your accent colour, numbers in the menu bar’s colour."
            case .capsule: return "Each reading is its own soft coloured chip."
            case .glow: return "Readings in a glowing gradient of your accent."
            case .terminal: return "Monospaced and lowercase, in your accent colour."
            case .traffic: return "Green when calm, amber then red when it matters."
            case .quiet: return "MacPeek’s icon only, with a count when something needs you."
            }
        }
        /// Whether the layout, meter, separator, spacing and colour options apply to this look.
        public var usesFineOptions: Bool { self == .native || self == .accent || self == .traffic || self == .glow }
        /// Whether this look can draw the CPU trend line.
        public var drawsTrend: Bool { self == .native || self == .accent || self == .traffic || self == .glow }
    }

    /// How a reading's label and value sit together.
    public enum Layout: String, CaseIterable, Codable, Sendable, Identifiable {
        /// "CPU 42%"
        case inline
        /// "42%": the value only, the most compact.
        case valuesOnly
        /// A small label above its value, as two lines.
        case stacked

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .inline: return "Label and value"
            case .valuesOnly: return "Value only"
            case .stacked: return "Stacked"
            }
        }
    }

    /// A small graphic before each percentage reading.
    public enum Meter: String, CaseIterable, Codable, Sendable, Identifiable {
        case none, bar, ring
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .none: return "None"
            case .bar: return "Bar"
            case .ring: return "Ring"
            }
        }
    }

    /// Where colour comes from.
    public enum ColorMode: String, CaseIterable, Codable, Sendable, Identifiable {
        /// Follows the menu bar, never coloured.
        case monochrome
        /// Follows the menu bar; orange and red only when a value needs attention (the default).
        case alerts
        /// Every value green, orange or red by how busy it is.
        case load
        /// Every value in one chosen colour; orange and red still when a value needs attention.
        case accent

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .monochrome: return "Monochrome"
            case .alerts: return "Warnings only"
            case .load: return "By load"
            case .accent: return "Custom colour"
            }
        }
        public var detail: String {
            switch self {
            case .monochrome: return "Matches the menu bar. Never coloured."
            case .alerts: return "Matches the menu bar; orange or red when a value is high."
            case .load: return "Green, orange or red by how busy each value is."
            case .accent: return "Your colour for every value; orange or red when a value is high."
            }
        }
    }

    /// The colours offered for `ColorMode.accent`, matching macOS's own accent colours.
    public enum Tint: String, CaseIterable, Codable, Sendable, Identifiable {
        case blue, purple, pink, red, orange, yellow, green, teal, graphite
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    public enum TextSize: String, CaseIterable, Codable, Sendable, Identifiable {
        case small, regular, large
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
        /// The value's point size in the inline and value-only layouts.
        public var points: Double {
            switch self {
            case .small: return 11
            case .regular: return 12
            case .large: return 13
            }
        }
    }

    public enum Typeface: String, CaseIterable, Codable, Sendable, Identifiable {
        /// San Francisco with fixed-width digits.
        case system
        /// SF Pro Rounded.
        case rounded
        /// SF Mono.
        case monospaced
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .system: return "System"
            case .rounded: return "Rounded"
            case .monospaced: return "Monospaced"
            }
        }
    }

    public enum Weight: String, CaseIterable, Codable, Sendable, Identifiable {
        case regular, medium, bold
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    /// What sits between two readings.
    public enum Separator: String, CaseIterable, Codable, Sendable, Identifiable {
        case space, line, dot
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .space: return "Space"
            case .line: return "Line"
            case .dot: return "Dot"
            }
        }
        /// The glyph drawn between readings, or nil for a plain gap.
        public var glyph: String? {
            switch self {
            case .space: return nil
            case .line: return "│"
            case .dot: return "·"
            }
        }
    }

    public enum Spacing: String, CaseIterable, Codable, Sendable, Identifiable {
        case tight, normal, wide
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
        /// Points of space on each side of a separator.
        public var gap: Double {
            switch self {
            case .tight: return 3
            case .normal: return 6
            case .wide: return 10
            }
        }
    }

    /// MacPeek's own symbol in the menu bar.
    public enum Icon: String, CaseIterable, Codable, Sendable, Identifiable {
        /// MacPeek's magnifier.
        case magnifier
        case gauge
        case waveform
        case chip
        /// No icon while readings are shown. With no readings the magnifier is always shown, so MacPeek can be found.
        case hidden

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .magnifier: return "MacPeek"
            case .gauge: return "Gauge"
            case .waveform: return "Pulse"
            case .chip: return "Chip"
            case .hidden: return "None"
            }
        }
        /// The SF Symbol drawn for this icon; nil for MacPeek's own drawing and for `hidden`.
        public var symbolName: String? {
            switch self {
            case .magnifier, .hidden: return nil
            case .gauge: return "gauge.with.dots.needle.50percent"
            case .waveform: return "waveform.path.ecg"
            case .chip: return "cpu"
            }
        }
    }

    public var look: Look
    /// A small line of the last minute of CPU use, drawn after the CPU reading.
    public var trendLine: Bool
    /// Use the app's accent colour (Settings ▸ Appearance) wherever the menu bar uses a colour of its own.
    public var followsAppAccent: Bool
    public var layout: Layout
    public var meter: Meter
    public var colorMode: ColorMode
    public var tint: Tint
    public var textSize: TextSize
    public var typeface: Typeface
    public var weight: Weight
    public var separator: Separator
    public var spacing: Spacing
    public var icon: Icon

    public init(look: Look = .native, trendLine: Bool = true, followsAppAccent: Bool = true, layout: Layout = .inline, meter: Meter = .none, colorMode: ColorMode = .alerts, tint: Tint = .blue,
                textSize: TextSize = .regular, typeface: Typeface = .system, weight: Weight = .medium,
                separator: Separator = .line, spacing: Spacing = .normal, icon: Icon = .magnifier) {
        self.look = look
        self.trendLine = trendLine
        self.followsAppAccent = followsAppAccent
        self.layout = layout
        self.meter = meter
        self.colorMode = colorMode
        self.tint = tint
        self.textSize = textSize
        self.typeface = typeface
        self.weight = weight
        self.separator = separator
        self.spacing = spacing
        self.icon = icon
    }

    /// The look MacPeek has always had.
    public static let `default` = MenuBarStyle()

    /// Whether the icon is drawn: always with no readings, so MacPeek can always be found in the menu bar.
    public func showsIcon(hasReadings: Bool) -> Bool { !hasReadings || icon != .hidden }

    /// The icon actually drawn: `hidden` falls back to the magnifier when there are no readings.
    public func effectiveIcon(hasReadings: Bool) -> Icon {
        icon == .hidden && !hasReadings ? .magnifier : icon
    }

    /// The colour a value takes, for the renderer.
    public enum ValueColor: Equatable, Sendable {
        /// The menu bar's own text colour.
        case primary
        case tint(Tint)
        case good, warning, critical
    }

    public func valueColor(for level: ReadoutLevel) -> ValueColor {
        switch look {
        case .native: break
        case .accent, .quiet, .capsule:
            switch level {
            case .normal: return .primary
            case .warning: return .warning
            case .critical: return .critical
            }
        case .traffic:
            switch level {
            case .normal: return .good
            case .warning: return .warning
            case .critical: return .critical
            }
        case .glow, .terminal:
            switch level {
            case .normal: return .tint(tint)
            case .warning: return .warning
            case .critical: return .critical
            }
        }
        switch colorMode {
        case .monochrome: return .primary
        case .alerts:
            switch level {
            case .normal: return .primary
            case .warning: return .warning
            case .critical: return .critical
            }
        case .load:
            switch level {
            case .normal: return .good
            case .warning: return .warning
            case .critical: return .critical
            }
        case .accent:
            switch level {
            case .normal: return .tint(tint)
            case .warning: return .warning
            case .critical: return .critical
            }
        }
    }

    /// True when these items would draw in the menu bar's colour only, so the item can be a template image that macOS
    /// tints for light and dark menu bars and for the highlighted state.
    public func isMonochrome(_ items: [ReadoutItem]) -> Bool {
        switch look {
        case .native, .quiet: return items.allSatisfy { valueColor(for: $0.level) == .primary }
        case .accent, .capsule, .glow, .terminal, .traffic: return items.isEmpty
        }
    }

    /// The readings that need attention, counted by the Quiet look's badge.
    public static func attentionCount(_ items: [ReadoutItem]) -> Int {
        items.filter { $0.level != .normal }.count
    }

    // MARK: Decoding with defaults

    private enum CodingKeys: String, CodingKey {
        case look, trendLine, followsAppAccent, layout, meter, colorMode, tint, textSize, typeface, weight, separator, spacing, icon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MenuBarStyle.default
        look = (try? c.decode(Look.self, forKey: .look)) ?? d.look
        trendLine = (try? c.decode(Bool.self, forKey: .trendLine)) ?? d.trendLine
        followsAppAccent = (try? c.decode(Bool.self, forKey: .followsAppAccent)) ?? d.followsAppAccent
        layout = (try? c.decode(Layout.self, forKey: .layout)) ?? d.layout
        meter = (try? c.decode(Meter.self, forKey: .meter)) ?? d.meter
        colorMode = (try? c.decode(ColorMode.self, forKey: .colorMode)) ?? d.colorMode
        tint = (try? c.decode(Tint.self, forKey: .tint)) ?? d.tint
        textSize = (try? c.decode(TextSize.self, forKey: .textSize)) ?? d.textSize
        typeface = (try? c.decode(Typeface.self, forKey: .typeface)) ?? d.typeface
        weight = (try? c.decode(Weight.self, forKey: .weight)) ?? d.weight
        separator = (try? c.decode(Separator.self, forKey: .separator)) ?? d.separator
        spacing = (try? c.decode(Spacing.self, forKey: .spacing)) ?? d.spacing
        icon = (try? c.decode(Icon.self, forKey: .icon)) ?? d.icon
    }
}

/// One-click looks for the menu bar. Each preset is a whole style; the person can change any part after.
public enum MenuBarPreset: String, CaseIterable, Sendable, Identifiable {
    case classic, minimal, dashboard, colorful, stacked

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classic: return "Classic"
        case .minimal: return "Minimal"
        case .dashboard: return "Meters"
        case .colorful: return "Colourful"
        case .stacked: return "Stacked"
        }
    }

    public var style: MenuBarStyle {
        switch self {
        case .classic:
            return .default
        case .minimal:
            return MenuBarStyle(trendLine: false, layout: .valuesOnly, meter: .none, colorMode: .monochrome, textSize: .regular,
                                typeface: .system, weight: .regular, separator: .space, spacing: .tight, icon: .hidden)
        case .dashboard:
            return MenuBarStyle(layout: .valuesOnly, meter: .bar, colorMode: .alerts, textSize: .regular,
                                typeface: .system, weight: .medium, separator: .space, spacing: .normal, icon: .magnifier)
        case .colorful:
            return MenuBarStyle(layout: .inline, meter: .ring, colorMode: .load, textSize: .regular,
                                typeface: .rounded, weight: .bold, separator: .dot, spacing: .normal, icon: .magnifier)
        case .stacked:
            return MenuBarStyle(trendLine: false, layout: .stacked, meter: .none, colorMode: .alerts, textSize: .regular,
                                typeface: .system, weight: .bold, separator: .space, spacing: .normal, icon: .hidden)
        }
    }

    /// The preset this style is exactly, if any.
    public static func matching(_ style: MenuBarStyle) -> MenuBarPreset? {
        allCases.first { $0.style == style }
    }
}
