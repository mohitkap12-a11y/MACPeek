#if os(macOS)
import SwiftUI
import AppKit

/// MacPeek's colours, one value for light and one for dark appearance, from the theme, accent and status colours chosen
/// in Settings ▸ Appearance. Each colour captures the current theme when it is read; `peekThemed` builds the views again
/// when the theme changes.
enum PeekTheme {
    private static var current: ThemeConfig { ThemeRuntime.shared.current }

    private static func neutral(_ key: KeyPath<ThemePalette, UInt32>, alpha: (ThemePalette) -> Double = { _ in 1 }) -> Color {
        let config = current
        let light = config.lightPalette, dark = config.darkPalette
        return Color(light: light[keyPath: key], dark: dark[keyPath: key], lightAlpha: alpha(light), darkAlpha: alpha(dark))
    }

    /// Cards let the backdrop show through a little in the glass themes as transparency rises.
    private static func cardAlpha(_ palette: ThemePalette) -> Double {
        guard palette.glassCards else { return 1 }
        return 1 - 0.45 * min(max(current.transparency, 0), 1)
    }

    static var ground: Color { neutral(\.ground) }
    static var card: Color { neutral(\.card, alpha: cardAlpha) }
    static var border: Color { neutral(\.border) }
    static var hairline: Color { neutral(\.hairline) }
    static var track: Color { neutral(\.track) }
    /// Secondary text with at least 4.5:1 contrast on `card` and `ground` in both appearances.
    static var muted: Color { neutral(\.muted) }
    static var freeSegment: Color { neutral(\.freeSegment) }
    static var noteBackground: Color { neutral(\.noteBackground) }
    static var noteBorder: Color { neutral(\.noteBorder) }
    static var warningText: Color { neutral(\.warningText) }

    /// The accent: buttons, selections, charts.
    static var accent: Color {
        let accent = current.accent
        return Color(light: accent.light, dark: accent.dark)
    }
    /// The accent's second colour (Aurora's gradients); the accent itself otherwise.
    static var accentSecond: Color {
        let accent = current.accent
        return Color(light: accent.second ?? accent.light, dark: accent.second ?? accent.dark)
    }
    /// Text and symbols drawn on the accent.
    static var onAccent: Color {
        let accent = current.accent
        return Color(light: accent.light.luminance > 0.5 ? 0x16161A : 0xFFFFFF, dark: accent.dark.luminance > 0.5 ? 0x16161A : 0xFFFFFF)
    }
    /// A soft accent background for selected rows and pills.
    static var pillBackground: Color {
        let config = current, accent = config.accent
        let light = accent.tile ?? accent.light.mixed(with: config.lightPalette.card, 0.86)
        let dark = accent.dark.mixed(with: config.darkPalette.card, 0.78)
        return Color(light: light, dark: dark)
    }
    /// Accent-coloured text on `pillBackground`.
    static var pillText: Color {
        let accent = current.accent
        let light = accent.light.luminance > 0.3 ? accent.light.mixed(with: 0x000000, 0.35) : accent.light
        let dark = accent.dark.luminance < 0.35 ? accent.dark.mixed(with: 0xFFFFFF, 0.45) : accent.dark.mixed(with: 0xFFFFFF, 0.25)
        return Color(light: light, dark: dark)
    }

    static var green: Color { status(\.calm) }
    static var amber: Color { status(\.busy) }
    static var red: Color { status(\.critical) }
    static var info: Color { status(\.info) }
    static var teal: Color { Color(light: 0x1F8A83, dark: 0x4CB5AE) }

    private static func status(_ key: KeyPath<StatusColors, (light: UInt32, dark: UInt32)>) -> Color {
        let pair = current.status[keyPath: key]
        return Color(light: pair.light, dark: pair.dark)
    }
}

extension Color {
    /// A colour that resolves to `light` or `dark` with the view's appearance. Values are 0xRRGGBB.
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: CGFloat(isDark ? darkAlpha : lightAlpha))
        })
    }
}

extension View {
    /// The card style of the launcher and the CPU, Memory and Disk screens.
    func themedCard(radius: CGFloat = 12, padding: CGFloat = 12) -> some View {
        modifier(ThemedCard(radius: radius, padding: padding))
    }
}

private struct ThemedCard: ViewModifier {
    let radius: CGFloat
    let padding: CGFloat
    @Environment(\.peekDensity) private var density

    func body(content: Content) -> some View {
        content.padding(padding * density.scale)
            .background(PeekTheme.card, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(PeekTheme.border))
    }
}

/// A small upper-case section label ("DETAILS", "TOP PROCESSES").
struct SectionLabel: View {
    let text: String
    var trailing: String? = nil

    var body: some View {
        HStack {
            Text(text)
            Spacer(minLength: 4)
            if let trailing { Text(trailing).monospacedDigit() }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(PeekTheme.muted)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The "Sampled" capsule shown on screens whose values are measured over an interval.
struct SampledPill: View {
    var text = "Sampled"

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(PeekTheme.pillText)
            .background(PeekTheme.pillBackground, in: Capsule())
    }
}

/// A coloured square used as a legend key.
struct LegendDot: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A label / value row with an optional legend key, as in the Details sections.
struct DetailRow: View {
    let label: String
    let value: String
    var dot: Color? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let dot { LegendDot(color: dot) } else { Color.clear.frame(width: 8, height: 8) }
            Text(label).foregroundStyle(PeekTheme.muted)
            Spacer(minLength: 4)
            Text(value).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled)
        }
        .font(.system(size: 13))
        .accessibilityElement(children: .combine)
    }
}
#endif
