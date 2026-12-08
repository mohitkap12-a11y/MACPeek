#if os(macOS)
import SwiftUI
import AppKit
import LookKit
import PeekKit

/// The look every view draws with, readable from any thread (colour providers run wherever AppKit resolves them).
final class ThemeRuntime: @unchecked Sendable {
    static let shared = ThemeRuntime()
    private let lock = NSLock()
    private var storage = LookSettings()

    var look: LookSettings {
        get { lock.lock(); defer { lock.unlock() }; return storage }
        set { lock.lock(); storage = newValue; lock.unlock() }
    }

    /// The theme and palette drawn for an appearance.
    func resolved(dark: Bool) -> (theme: ThemeID, palette: ThemePalette, accent: Accent, status: StatusPalette, transparency: Double) {
        let look = self.look
        let theme = look.effectiveTheme(systemIsDark: dark)
        return (theme, theme.palette(dark: dark || theme.isDark), look.accent(for: theme), look.statusPalette, look.transparency)
    }
}

/// MacPeek's colours. Each resolves at draw time from the chosen theme (Liquid Glass, Bento, Aurora, Graphite), its
/// accent, light or dark, and the status colours (standard or colour-blind safe). Every screen, built-in or not, uses
/// these, so they all follow the look.
enum PeekTheme {
    static let ground = Color.themed { $0.palette.ground.nsColor }
    static let card = Color.themed { $0.palette.card.nsColor }
    static let border = Color.themed { $0.palette.cardBorder.nsColor }
    static let hairline = Color.themed { $0.palette.separator.nsColor }
    static let track = Color.themed { $0.palette.text.nsColor.withAlphaComponent(0.1) }
    /// Secondary text with at least 4.5:1 contrast on every theme's ground (checked in LookKitTests).
    static let muted = Color.themed { $0.palette.secondaryText.nsColor }
    static let text = Color.themed { $0.palette.text.nsColor }

    static let accent = Color.themed { $0.accent.color.nsColor }
    /// The second stop of a gradient accent (Aurora, Multicolour); the accent itself otherwise.
    static let accentEnd = Color.themed { ($0.accent.end ?? $0.accent.color).nsColor }
    /// Bento's tile fill for the accent; a faint accent wash elsewhere.
    static let accentTile = Color.themed { resolved in
        resolved.accent.tile?.nsColor ?? resolved.accent.color.nsColor.withAlphaComponent(0.12)
    }
    static let amber = Color.themed { $0.status.warn.nsColor }
    static let red = Color.themed { $0.status.bad.nsColor }
    static let green = Color.themed { $0.status.good.nsColor }
    static let teal = Color(light: 0x1F8A83, dark: 0x4CB5AE)
    static let freeSegment = Color.themed { $0.palette.text.nsColor.withAlphaComponent(0.16) }
    static let pillBackground = Color.themed { $0.accent.color.nsColor.withAlphaComponent(0.14) }
    static let pillText = Color.themed { $0.accent.color.nsColor }
    static let noteBackground = Color(light: 0xFDF6E7, dark: 0x221C10)
    static let noteBorder = Color(light: 0xF0DCB0, dark: 0x4A3A17)
    static let warningText = Color(light: 0x8A5410, dark: 0xF0BD5C)

    /// The accent as a fill: a gradient for Aurora and Multicolour, flat otherwise.
    static var accentFill: LinearGradient {
        LinearGradient(colors: [accent, accentEnd], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func color(for tone: PeekTone?) -> Color {
        switch tone ?? .neutral {
        case .neutral: return text
        case .accent: return accent
        case .good: return green
        case .warn: return amber
        case .bad: return red
        }
    }
}

extension HexColor {
    var nsColor: NSColor {
        let (red, green, blue, alpha) = rgba
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
    var color: Color { Color(nsColor: nsColor) }
}

extension Color {
    /// A colour that resolves to `light` or `dark` with the view's appearance. Values are 0xRRGGBB.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    /// A colour worked out from the current look for the view's appearance.
    static func themed(_ make: @escaping @Sendable ((theme: ThemeID, palette: ThemePalette, accent: Accent, status: StatusPalette, transparency: Double)) -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            make(ThemeRuntime.shared.resolved(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua))
        })
    }
}

extension View {
    /// The card style of the launcher and the CPU, Memory and Disk screens.
    func themedCard(radius: CGFloat = 12, padding: CGFloat = 12) -> some View {
        self.padding(padding).modifier(ThemedSurface(radius: radius))
    }

    /// The window or popover ground: frosted glass on Liquid Glass (and Aurora), the theme's flat ground otherwise.
    func themedGround() -> some View { modifier(ThemedGround()) }
}

/// A card: frosted on glass themes (tinted by the theme's card colour), flat and bordered on Bento and Graphite.
struct ThemedSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let resolved = ThemeRuntime.shared.resolved(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if resolved.palette.translucent {
            content
                .background(.thinMaterial, in: shape)
                .background(PeekTheme.card.opacity(0.55), in: shape)
                .overlay(shape.strokeBorder(PeekTheme.border))
        } else {
            content
                .background(PeekTheme.card, in: shape)
                .overlay(shape.strokeBorder(PeekTheme.border))
        }
    }
}

struct ThemedGround: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let resolved = ThemeRuntime.shared.resolved(dark: scheme == .dark)
        if resolved.palette.translucent {
            // Transparency 0 is solid ground; 1 shows the most of what is behind.
            content.background(
                ZStack {
                    VisualEffectBackground(material: .popover)
                    PeekTheme.ground.opacity(1 - 0.75 * resolved.transparency)
                    if resolved.theme == .aurora {
                        LinearGradient(colors: [PeekTheme.accent.opacity(0.18), .clear, PeekTheme.accentEnd.opacity(0.14)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                .ignoresSafeArea()
            )
        } else {
            content.background(PeekTheme.ground.ignoresSafeArea())
        }
    }
}

/// AppKit's behind-window blur, for the glass themes.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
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
