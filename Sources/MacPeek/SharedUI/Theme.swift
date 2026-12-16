#if os(macOS)
import AppKit
import SwiftUI

// MARK: - Themes

/// MacPeek's four looks. Liquid Glass (the default) and Bento have a light and a dark variant; Aurora and Graphite are
/// dark themes and always use dark appearance.
enum AppTheme: String, CaseIterable, Identifiable, Codable {
    case liquidGlass, bento, aurora, graphite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liquidGlass: return "Liquid Glass"
        case .bento: return "Bento"
        case .aurora: return "Aurora"
        case .graphite: return "Graphite"
        }
    }

    var caption: String {
        switch self {
        case .liquidGlass: return "Light, translucent"
        case .bento: return "Warm paper, tile colours"
        case .aurora: return "Dark glass, gradient accents"
        case .graphite: return "Solid, dense, pro"
        }
    }

    /// The line under the name in the theme picker.
    var shortCaption: String {
        switch self {
        case .liquidGlass: return "Default"
        case .bento: return "Warm paper"
        case .aurora: return "Dark glass"
        case .graphite: return "Solid, pro"
        }
    }

    /// Aurora and Graphite are dark only.
    var isDarkOnly: Bool { self == .aurora || self == .graphite }

    /// The transparency a theme starts with, 0 (solid) to 1 (clear).
    var defaultTransparency: Double {
        switch self {
        case .liquidGlass: return 0.25
        case .aurora: return 0.25
        case .bento, .graphite: return 0
        }
    }

    var accents: [ThemeAccent] {
        switch self {
        case .liquidGlass:
            return [
                ThemeAccent(id: "blue", name: "Blue", light: 0x3478F6, dark: 0x4A90FF),
                ThemeAccent(id: "indigo", name: "Indigo", light: 0x5E5CE6, dark: 0x8584FF),
                ThemeAccent(id: "teal", name: "Teal", light: 0x30B0C7, dark: 0x40C8E0),
                ThemeAccent(id: "green", name: "Green", light: 0x34C759, dark: 0x30D158),
                ThemeAccent(id: "orange", name: "Orange", light: 0xFF9F0A, dark: 0xFF9F0A),
                ThemeAccent(id: "pink", name: "Pink", light: 0xFF375F, dark: 0xFF6482),
                ThemeAccent(id: "multicolour", name: "Multicolour", light: 0x3478F6, dark: 0x4A90FF, swatch: .multicolour),
            ]
        case .bento:
            // Two-tone: a pale tile colour and a strong ink. Light mode uses the ink, dark mode the tile colour.
            return [
                ThemeAccent(id: "sky", name: "Sky", light: 0x3456C9, dark: 0xB4C6FF, tile: 0xD9E4FF),
                ThemeAccent(id: "peach", name: "Peach", light: 0xC2410C, dark: 0xFCC79A, tile: 0xFDE3C8),
                ThemeAccent(id: "mint", name: "Mint", light: 0x15803D, dark: 0x9EDDBA, tile: 0xD6F0E2),
                ThemeAccent(id: "butter", name: "Butter", light: 0xA16207, dark: 0xF5D774, tile: 0xFBECB8),
                ThemeAccent(id: "rose", name: "Rose", light: 0xBE123C, dark: 0xF7A8B8, tile: 0xFBD5DC),
                ThemeAccent(id: "sage", name: "Sage", light: 0x4D7C0F, dark: 0xC5DD94, tile: 0xE4EFC9),
                ThemeAccent(id: "ink", name: "Ink", light: 0x1D1B16, dark: 0xECE8DF, tile: 0xECE8DF),
            ]
        case .aurora:
            return [
                ThemeAccent(id: "pinkCyan", name: "Pink→Cyan", light: 0xE0367F, dark: 0xFF5FA2, second: 0x36D6FF),
                ThemeAccent(id: "violetBlue", name: "Violet→Blue", light: 0x7C5CE0, dark: 0xA78BFA, second: 0x3B82F6),
                ThemeAccent(id: "sunrise", name: "Sunrise", light: 0xE8820A, dark: 0xFF9F0A, second: 0xFF375F),
                ThemeAccent(id: "lagoon", name: "Lagoon", light: 0x0F9488, dark: 0xA3E635, second: 0x14B8A6),
                ThemeAccent(id: "ember", name: "Ember", light: 0xE11D48, dark: 0xFDE047, second: 0xF43F5E),
                ThemeAccent(id: "ice", name: "Ice", light: 0x0891B2, dark: 0x67E8F9, second: 0xFFFFFF),
            ]
        case .graphite:
            return [
                ThemeAccent(id: "teal", name: "Teal", light: 0x0F9488, dark: 0x2DD4BF),
                ThemeAccent(id: "amber", name: "Amber", light: 0xB45309, dark: 0xF59E0B),
                ThemeAccent(id: "lime", name: "Lime", light: 0x4D7C0F, dark: 0xA3E635),
                ThemeAccent(id: "sky", name: "Sky", light: 0x0369A1, dark: 0x38BDF8),
                ThemeAccent(id: "coral", name: "Coral", light: 0xE11D48, dark: 0xFB7185),
                ThemeAccent(id: "mono", name: "Mono", light: 0x3F3F46, dark: 0xE5E5E5),
            ]
        }
    }

    var defaultAccent: ThemeAccent { accents[0] }

    /// The neutral colours of this theme for one appearance.
    func palette(dark: Bool) -> ThemePalette {
        switch (self, dark) {
        case (.liquidGlass, false), (.aurora, false), (.graphite, false): return .glassLight
        case (.liquidGlass, true): return .glassDark
        case (.bento, false): return .bentoLight
        case (.bento, true): return .bentoDark
        case (.aurora, true): return .aurora
        case (.graphite, true): return .graphite
        }
    }
}

/// What Liquid Glass and Bento look like in dark appearance: their own dark variant, or Aurora's or Graphite's colours.
enum DarkThemeChoice: String, CaseIterable, Identifiable, Codable {
    case themeDark, aurora, graphite

    var id: String { rawValue }

    func title(for theme: AppTheme) -> String {
        switch self {
        case .themeDark: return theme == .bento ? "Bento dark" : "Glass dark"
        case .aurora: return "Aurora"
        case .graphite: return "Graphite"
        }
    }
}

/// How roomy rows and cards are across the popover and Settings.
enum Density: String, CaseIterable, Identifiable, Codable {
    case compact, regular, roomy

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Scales card padding.
    var scale: CGFloat {
        switch self {
        case .compact: return 0.75
        case .regular: return 1
        case .roomy: return 1.3
        }
    }

    var controlSize: ControlSize {
        switch self {
        case .compact: return .small
        case .regular: return .regular
        case .roomy: return .large
        }
    }
}

// MARK: - Accents

/// One accent colour of a theme. `light` is used on light backgrounds, `dark` on dark ones; Aurora's accents are
/// gradients to `second`, Bento's are two-tone with a pale `tile`.
struct ThemeAccent: Identifiable, Equatable {
    enum Swatch: Equatable { case plain, multicolour }

    let id: String
    let name: String
    let light: UInt32
    let dark: UInt32
    var second: UInt32? = nil
    var tile: UInt32? = nil
    var swatch: Swatch = .plain

    /// A person's own colour, from "Custom…".
    static func custom(_ hex: UInt32) -> ThemeAccent {
        ThemeAccent(id: "custom", name: "Custom", light: hex, dark: hex.mixed(with: 0xFFFFFF, 0.18))
    }

    /// The colours its swatch shows.
    var swatchColors: [Color] {
        switch swatch {
        case .multicolour:
            return [0x3478F6, 0x34C759, 0xFF9F0A, 0xFF375F, 0x5E5CE6, 0x3478F6].map { Color(hex: $0) }
        case .plain:
            if let second { return [Color(hex: dark), Color(hex: second)] }
            return [Color(light: light, dark: dark)]
        }
    }
}

// MARK: - Palettes

/// A theme's neutral colours for one appearance, as 0xRRGGBB. `wash` is the backdrop's soft colour fields.
struct ThemePalette: Equatable {
    var ground: UInt32
    var card: UInt32
    var border: UInt32
    var hairline: UInt32
    var track: UInt32
    var muted: UInt32
    var freeSegment: UInt32
    var noteBackground: UInt32
    var noteBorder: UInt32
    var warningText: UInt32
    var wash: [UInt32]
    /// How strongly cards keep their colour as transparency rises.
    var glassCards: Bool

    static let glassLight = ThemePalette(ground: 0xF3F4FA, card: 0xFFFFFF, border: 0xE1E2EA, hairline: 0xEBECF1, track: 0xE6E7EE,
                                         muted: 0x5B5B6B, freeSegment: 0xD6D6DE, noteBackground: 0xFDF6E7, noteBorder: 0xF0DCB0,
                                         warningText: 0x8A5410, wash: [0xA9C4FF, 0xF7C2DA, 0xC7F3E6], glassCards: true)
    static let glassDark = ThemePalette(ground: 0x111218, card: 0x1C1D25, border: 0x2D2E38, hairline: 0x24252D, track: 0x2E2F39,
                                        muted: 0xA3A3B0, freeSegment: 0x3B3C47, noteBackground: 0x221C10, noteBorder: 0x4A3A17,
                                        warningText: 0xF0BD5C, wash: [0x2B3A78, 0x5A2646, 0x1A4F48], glassCards: true)
    static let bentoLight = ThemePalette(ground: 0xF3EEE4, card: 0xFBF9F4, border: 0xE2DACA, hairline: 0xEBE4D5, track: 0xE7E0D0,
                                         muted: 0x655E51, freeSegment: 0xD8D0BF, noteBackground: 0xFDF3DC, noteBorder: 0xEED8A8,
                                         warningText: 0x8A5410, wash: [0xD9E4FF, 0xFDE3C8, 0xD6F0E2], glassCards: false)
    static let bentoDark = ThemePalette(ground: 0x181713, card: 0x23211C, border: 0x36332C, hairline: 0x2B2924, track: 0x38352E,
                                        muted: 0xADA696, freeSegment: 0x46423A, noteBackground: 0x2A2213, noteBorder: 0x4F3F1C,
                                        warningText: 0xF0BD5C, wash: [0x23304F, 0x4A3322, 0x1F3B2C], glassCards: false)
    static let aurora = ThemePalette(ground: 0x090A13, card: 0x161727, border: 0x2B2C47, hairline: 0x202136, track: 0x2B2C45,
                                     muted: 0xA9ABC7, freeSegment: 0x3A3B59, noteBackground: 0x231B10, noteBorder: 0x4C3A17,
                                     warningText: 0xF0BD5C, wash: [0x3B1D6E, 0x07080F, 0x0E4A63], glassCards: true)
    static let graphite = ThemePalette(ground: 0x121316, card: 0x181A1E, border: 0x26282D, hairline: 0x1D1F23, track: 0x2A2C31,
                                       muted: 0xA1A1AA, freeSegment: 0x3A3C42, noteBackground: 0x201B10, noteBorder: 0x463816,
                                       warningText: 0xF0BD5C, wash: [0x1D1F23, 0x121316, 0x181A1E], glassCards: false)
}

/// Calm, busy, critical and info colours, the same in every theme. The colour-blind-safe set is Okabe–Ito.
struct StatusColors {
    let calm: (light: UInt32, dark: UInt32)
    let busy: (light: UInt32, dark: UInt32)
    let critical: (light: UInt32, dark: UInt32)
    let info: (light: UInt32, dark: UInt32)

    /// Light values are darker than the swatches so they stay readable as text on light cards.
    static let standard = StatusColors(calm: (0x1F8A4C, 0x34C759), busy: (0xA3611F, 0xFF9F0A),
                                       critical: (0xD4372C, 0xFF453A), info: (0x2A62C9, 0x3478F6))
    static let colorBlindSafe = StatusColors(calm: (0x007A5A, 0x2FBF95), busy: (0x9A5F00, 0xE69F00),
                                             critical: (0xB84A00, 0xF07B2A), info: (0x0062A0, 0x56A8E0))
}

// MARK: - The current theme

/// Everything that decides MacPeek's colours, set by `AppSettings` and read by `PeekTheme`.
struct ThemeConfig: Equatable {
    var theme: AppTheme = .liquidGlass
    var darkChoice: DarkThemeChoice = .themeDark
    var accent: ThemeAccent = AppTheme.liquidGlass.defaultAccent
    var transparency: Double = AppTheme.liquidGlass.defaultTransparency
    var density: Density = .regular
    var colorBlindSafe = false

    var lightPalette: ThemePalette { theme.palette(dark: false) }

    var darkPalette: ThemePalette {
        if theme.isDarkOnly { return theme.palette(dark: true) }
        switch darkChoice {
        case .themeDark: return theme.palette(dark: true)
        case .aurora: return ThemePalette.aurora
        case .graphite: return ThemePalette.graphite
        }
    }

    var status: StatusColors { colorBlindSafe ? .colorBlindSafe : .standard }

    /// How much of the ground colour covers the backdrop: 1 is solid.
    var groundOpacity: Double { 1 - 0.7 * min(max(transparency, 0), 1) }
}

/// The theme in use, readable from anywhere. Colours capture their values when created, so drawing never reads this.
final class ThemeRuntime: @unchecked Sendable {
    static let shared = ThemeRuntime()
    private let lock = NSLock()
    private var config = ThemeConfig()

    var current: ThemeConfig {
        get { lock.lock(); defer { lock.unlock() }; return config }
        set { lock.lock(); config = newValue; lock.unlock() }
    }
}

// MARK: - Colour helpers

extension UInt32 {
    /// This 0xRRGGBB colour mixed towards `other` by `amount` (0...1).
    func mixed(with other: UInt32, _ amount: Double) -> UInt32 {
        func channel(_ value: UInt32, _ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) }
        var result: UInt32 = 0
        for shift: UInt32 in [16, 8, 0] {
            let mixed = channel(self, shift) * (1 - amount) + channel(other, shift) * amount
            result |= UInt32(Swift.min(Swift.max(mixed.rounded(), 0), 255)) << shift
        }
        return result
    }

    /// Relative luminance, 0 (black) to 1 (white).
    var luminance: Double {
        func linear(_ shift: UInt32) -> Double {
            let c = Double((self >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat((self >> 16) & 0xFF) / 255, green: CGFloat((self >> 8) & 0xFF) / 255,
                blue: CGFloat(self & 0xFF) / 255, alpha: 1)
    }
}

extension NSColor {
    var hexValue: UInt32 {
        let c = usingColorSpace(.sRGB) ?? self
        func byte(_ v: CGFloat) -> UInt32 { UInt32(min(max((v * 255).rounded(), 0), 255)) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(nsColor: hex.nsColor.withAlphaComponent(opacity))
    }
}

// MARK: - Backdrop

/// The window and popover background: a blur of what is behind, the theme's colour wash, and its ground colour on top,
/// as solid as the Transparency setting asks.
struct ThemeBackdrop: View {
    /// Settings window: blur the desktop behind the window. Popover: the popover already has its own material.
    var behindWindow = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let config = ThemeRuntime.shared.current
        let dark = colorScheme == .dark
        let palette = dark ? config.darkPalette : config.lightPalette
        let opacity = config.groundOpacity
        ZStack {
            if opacity < 1 {
                VisualEffectBackground(material: behindWindow ? .underWindowBackground : .popover,
                                       blending: behindWindow ? .behindWindow : .withinWindow)
                wash(palette, dark: dark)
                    .opacity(dark ? 0.75 : 0.55)
            }
            Color(hex: palette.ground).opacity(opacity)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func wash(_ palette: ThemePalette, dark: Bool) -> some View {
        let colors = palette.wash.map { Color(hex: $0) }
        return GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(colors: [colors[0], colors[1 % colors.count], colors[2 % colors.count]],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [colors[0], .clear], center: UnitPoint(x: 0.1, y: 0.1),
                               startRadius: 0, endRadius: max(size.width, size.height) * 0.7)
                RadialGradient(colors: [colors[1 % colors.count], .clear], center: UnitPoint(x: 0.95, y: 0.9),
                               startRadius: 0, endRadius: max(size.width, size.height) * 0.6)
            }
        }
    }
}

/// An `NSVisualEffectView` for SwiftUI.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .followsWindowActiveState
        view.material = material
        view.blendingMode = blending
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
    }
}

// MARK: - Density

private struct DensityKey: EnvironmentKey {
    static let defaultValue: Density = .regular
}

extension EnvironmentValues {
    var peekDensity: Density {
        get { self[DensityKey.self] }
        set { self[DensityKey.self] = newValue }
    }
}

extension View {
    /// Applies the chosen theme to a window's or the popover's content: appearance, accent, density and backdrop.
    func peekThemed(_ settings: AppSettings, behindWindow: Bool) -> some View {
        self.background(ThemeBackdrop(behindWindow: behindWindow))
            .preferredColorScheme(settings.resolvedAppearance.colorScheme)
            .tint(PeekTheme.accent)
            .environment(\.peekDensity, settings.density)
            .controlSize(settings.density.controlSize)
            // Colours are captured when views are built, so the whole tree is built again when the theme changes.
            .id(settings.themeIdentity)
    }
}
#endif
