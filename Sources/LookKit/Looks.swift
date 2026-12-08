import Foundation

/// MacPeek's look, without any UI: themes, accents, menu-bar looks and status colours as data the app turns into
/// SwiftUI colours, and Settings and MCP list and change by id.

/// sRGB colour as `#rrggbb` (or `#rrggbbaa`).
public struct HexColor: Codable, Equatable, Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public var hex: String
    public init(_ hex: String) { self.hex = hex }
    public init(stringLiteral value: String) { hex = value }
    public var description: String { hex }

    /// Components 0...1 (alpha 1 unless given).
    public var rgba: (red: Double, green: Double, blue: Double, alpha: Double) {
        var string = hex.trimmingCharacters(in: .whitespaces)
        if string.hasPrefix("#") { string.removeFirst() }
        let value = UInt64(string, radix: 16) ?? 0
        if string.count == 8 {
            return (Double((value >> 24) & 0xFF) / 255, Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255,
                    Double(value & 0xFF) / 255)
        }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255, 1)
    }

    /// WCAG relative luminance.
    public var luminance: Double {
        func channel(_ value: Double) -> Double { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let (r, g, b, _) = rgba
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    /// WCAG contrast ratio with `other`, 1...21.
    public func contrast(with other: HexColor) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// An accent a theme offers. `end` makes it a gradient (Aurora); `tile` is Bento's tile fill.
public struct Accent: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var color: HexColor
    public var end: HexColor?
    public var tile: HexColor?

    public init(id: String, name: String, color: HexColor, end: HexColor? = nil, tile: HexColor? = nil) {
        self.id = id; self.name = name; self.color = color; self.end = end; self.tile = tile
    }
}

public enum ThemeID: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Liquid Glass: translucent, light by default (the default theme).
    case glass
    /// Bento: paper ground with coloured tiles.
    case bento
    /// Aurora: dark glass with gradient accents.
    case aurora
    /// Graphite: solid dark, for focus.
    case graphite

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .glass: return "Liquid Glass"
        case .bento: return "Bento"
        case .aurora: return "Aurora"
        case .graphite: return "Graphite"
        }
    }

    public var summary: String {
        switch self {
        case .glass: return "Translucent and light. Follows your wallpaper."
        case .bento: return "Paper and colour tiles. Calm and readable."
        case .aurora: return "Dark glass with gradient accents."
        case .graphite: return "Solid dark and quiet, for focus."
        }
    }

    /// Whether the theme itself is dark (Glass and Bento have dark variants used in Dark mode).
    public var isDark: Bool { self == .aurora || self == .graphite }

    public var accents: [Accent] {
        switch self {
        case .glass:
            return [Accent(id: "blue", name: "Blue", color: "#3478f6"), Accent(id: "indigo", name: "Indigo", color: "#5856d6"),
                    Accent(id: "teal", name: "Teal", color: "#14a3b8"), Accent(id: "green", name: "Green", color: "#2f9e44"),
                    Accent(id: "orange", name: "Orange", color: "#f08c00"), Accent(id: "pink", name: "Pink", color: "#e64980"),
                    Accent(id: "multicolor", name: "Multicolour", color: "#3478f6", end: "#e64980")]
        case .bento:
            return [Accent(id: "sky", name: "Sky", color: "#3456c9", tile: "#d9e4ff"),
                    Accent(id: "peach", name: "Peach", color: "#c2410c", tile: "#fde3c8"),
                    Accent(id: "mint", name: "Mint", color: "#15803d", tile: "#d6f0e2"),
                    Accent(id: "butter", name: "Butter", color: "#a16207", tile: "#fdf0c4"),
                    Accent(id: "rose", name: "Rose", color: "#be123c", tile: "#fde0e6"),
                    Accent(id: "sage", name: "Sage", color: "#4d7c0f", tile: "#e4ecd6"),
                    Accent(id: "ink", name: "Ink", color: "#1d1b16", tile: "#ebe7dd")]
        case .aurora:
            return [Accent(id: "aurora", name: "Aurora", color: "#ff5fa2", end: "#36d6ff"),
                    Accent(id: "violet", name: "Violet → Blue", color: "#a855f7", end: "#3b82f6"),
                    Accent(id: "sunrise", name: "Sunrise", color: "#fb7185", end: "#fbbf24"),
                    Accent(id: "lagoon", name: "Lagoon", color: "#2dd4bf", end: "#3b82f6"),
                    Accent(id: "ember", name: "Ember", color: "#f97316", end: "#ef4444"),
                    Accent(id: "ice", name: "Ice", color: "#a5f3fc", end: "#e0e7ff")]
        case .graphite:
            return [Accent(id: "teal", name: "Teal", color: "#2dd4bf"), Accent(id: "amber", name: "Amber", color: "#fbbf24"),
                    Accent(id: "lime", name: "Lime", color: "#a3e635"), Accent(id: "sky", name: "Sky", color: "#38bdf8"),
                    Accent(id: "coral", name: "Coral", color: "#fb7185"), Accent(id: "mono", name: "Mono", color: "#e5e7eb")]
        }
    }

    public var defaultAccent: Accent { accents[0] }

    public func accent(_ id: String?) -> Accent { accents.first { $0.id == id } ?? defaultAccent }

    /// Ground, card, border and text colours for light (`dark == false`) and dark rendering.
    public func palette(dark: Bool) -> ThemePalette {
        switch (self, dark) {
        case (.glass, false):
            return ThemePalette(ground: "#f4f6fbcc", card: "#ffffffb3", cardBorder: "#ffffffe6", text: "#1c1c1e", secondaryText: "#5b6170",
                                separator: "#0000001a", translucent: true)
        case (.glass, true):
            return ThemePalette(ground: "#1c1c22cc", card: "#2c2c3499", cardBorder: "#ffffff1f", text: "#f5f5f7", secondaryText: "#a1a1aa",
                                separator: "#ffffff1a", translucent: true)
        case (.bento, false):
            return ThemePalette(ground: "#fbf9f4", card: "#ffffff", cardBorder: "#ebe5d8", text: "#1d1b16", secondaryText: "#6b655a",
                                separator: "#e7e1d3", translucent: false)
        case (.bento, true):
            return ThemePalette(ground: "#1b1a17", card: "#25231f", cardBorder: "#34312a", text: "#f4f1ea", secondaryText: "#a8a296",
                                separator: "#34312a", translucent: false)
        case (.aurora, _):
            return ThemePalette(ground: "#161626", card: "#ffffff12", cardBorder: "#ffffff1f", text: "#f5f5ff", secondaryText: "#a8a8c8",
                                separator: "#ffffff14", translucent: true)
        case (.graphite, _):
            return ThemePalette(ground: "#121316", card: "#181a1e", cardBorder: "#26282d", text: "#e8e9ec", secondaryText: "#8b8f98",
                                separator: "#26282d", translucent: false)
        }
    }
}

public struct ThemePalette: Equatable, Sendable {
    public var ground: HexColor
    public var card: HexColor
    public var cardBorder: HexColor
    public var text: HexColor
    public var secondaryText: HexColor
    public var separator: HexColor
    /// Drawn over a blur material (glass) rather than solid.
    public var translucent: Bool
}

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case auto, light, dark
    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// What Dark mode shows when the light theme is Glass or Bento.
public enum DarkThemeChoice: String, Codable, CaseIterable, Sendable {
    /// The light theme's own dark variant.
    case same
    case aurora
    case graphite
    public var title: String {
        switch self {
        case .same: return "Same theme, dark"
        case .aurora: return "Aurora"
        case .graphite: return "Graphite"
        }
    }
}

public enum Density: String, Codable, CaseIterable, Sendable {
    case compact, regular, roomy
    public var title: String { rawValue.capitalized }
    /// Spacing multiplier.
    public var scale: Double {
        switch self {
        case .compact: return 0.8
        case .regular: return 1
        case .roomy: return 1.2
        }
    }
}

/// How MacPeek draws its readout in the menu bar.
public enum MenuBarLook: String, Codable, CaseIterable, Sendable {
    /// Monochrome like the system's own items.
    case native
    /// Values in the accent colour.
    case accent
    /// A filled capsule.
    case capsule
    /// Accent with a soft glow, for dark menu bars.
    case glow
    /// Monospaced, terminal green.
    case terminal
    /// Each value coloured by status (green, amber, red).
    case traffic
    /// Only shows values when something needs attention.
    case quiet

    public var title: String {
        switch self {
        case .native: return "Native"
        case .accent: return "Accent"
        case .capsule: return "Capsule"
        case .glow: return "Glow"
        case .terminal: return "Terminal"
        case .traffic: return "Traffic light"
        case .quiet: return "Quiet"
        }
    }
}

/// Colours for good / warning / bad. The colour-blind-safe set uses Okabe–Ito blue, orange and vermillion.
public enum StatusPalette: String, Codable, CaseIterable, Sendable {
    case standard, colorBlindSafe

    public var title: String { self == .standard ? "Standard" : "Colour-blind safe" }

    public var good: HexColor { self == .standard ? "#30a46c" : "#0072b2" }
    public var warn: HexColor { self == .standard ? "#f5a524" : "#e69f00" }
    public var bad: HexColor { self == .standard ? "#e5484d" : "#d55e00" }
}

/// Everything about MacPeek's look, saved as one value.
public struct LookSettings: Codable, Equatable, Sendable {
    public var theme: ThemeID
    /// Accent id per theme, so switching theme and back keeps each choice.
    public var accents: [String: String]
    public var mode: AppearanceMode
    public var darkTheme: DarkThemeChoice
    /// 0 (solid) … 1 (most see-through). Glass and Aurora only.
    public var transparency: Double
    public var density: Density
    public var menuBarLook: MenuBarLook
    public var menuBarFollowsAccent: Bool
    public var statusPalette: StatusPalette

    public init(theme: ThemeID = .glass, accents: [String: String] = [:], mode: AppearanceMode = .auto, darkTheme: DarkThemeChoice = .same,
                transparency: Double = 0.6, density: Density = .regular, menuBarLook: MenuBarLook = .native,
                menuBarFollowsAccent: Bool = false, statusPalette: StatusPalette = .standard) {
        self.theme = theme; self.accents = accents; self.mode = mode; self.darkTheme = darkTheme; self.transparency = transparency
        self.density = density; self.menuBarLook = menuBarLook; self.menuBarFollowsAccent = menuBarFollowsAccent
        self.statusPalette = statusPalette
    }

    private enum CodingKeys: String, CodingKey {
        case theme, accents, mode, darkTheme, transparency, density, menuBarLook, menuBarFollowsAccent, statusPalette
    }

    /// Unknown or missing values fall back to defaults, so older and newer builds read each other's settings.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LookSettings()
        func decode<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        theme = decode(.theme, defaults.theme)
        accents = decode(.accents, defaults.accents)
        mode = decode(.mode, defaults.mode)
        darkTheme = decode(.darkTheme, defaults.darkTheme)
        transparency = min(max(decode(.transparency, defaults.transparency), 0), 1)
        density = decode(.density, defaults.density)
        menuBarLook = decode(.menuBarLook, defaults.menuBarLook)
        menuBarFollowsAccent = decode(.menuBarFollowsAccent, defaults.menuBarFollowsAccent)
        statusPalette = decode(.statusPalette, defaults.statusPalette)
    }

    public func accent(for theme: ThemeID) -> Accent { theme.accent(accents[theme.rawValue]) }
    public var accent: Accent { accent(for: theme) }

    public mutating func setAccent(_ id: String, for theme: ThemeID? = nil) throws {
        let theme = theme ?? self.theme
        guard theme.accents.contains(where: { $0.id == id }) else {
            throw LookError("\(theme.title) has no accent \(id). Choose one of: \(theme.accents.map(\.id).joined(separator: ", ")).")
        }
        accents[theme.rawValue] = id
    }

    /// Whether to draw dark, given the system appearance.
    public func isDark(systemIsDark: Bool) -> Bool {
        if theme.isDark { return true }
        switch mode {
        case .auto: return systemIsDark
        case .light: return false
        case .dark: return true
        }
    }

    /// The theme actually drawn: Dark mode can swap Glass or Bento for Aurora or Graphite.
    public func effectiveTheme(systemIsDark: Bool) -> ThemeID {
        guard !theme.isDark, isDark(systemIsDark: systemIsDark) else { return theme }
        switch darkTheme {
        case .same: return theme
        case .aurora: return .aurora
        case .graphite: return .graphite
        }
    }
}

public struct LookError: Error, Equatable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
