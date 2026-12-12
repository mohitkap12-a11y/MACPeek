#if os(macOS)
import SwiftUI
import AppKit
import VitalsKit

/// Settings ▸ Appearance: theme, accent, mode, transparency, density, status colours and the menu bar's look. Every
/// change applies at once to this window, the popover and the menu bar.
struct AppearanceSettingsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var window: SettingsWindowController
    @EnvironmentObject private var monitor: VitalsMonitor
    /// The slider's value while it is dragged; saved when it is let go, so the window is not rebuilt mid-drag.
    @State private var transparency: Double?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsCaps("Theme")
                    ThemeGallery(selection: $settings.theme)
                }
                lookCard
                menuBarCard
                HStack {
                    Spacer()
                    Button("Reset Appearance") { settings.resetAppearance() }
                        .disabled(isDefault)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
    }

    private var isDefault: Bool {
        settings.theme == .liquidGlass && settings.accentID == AppTheme.liquidGlass.defaultAccent.id
            && settings.appearance == .system && settings.darkTheme == .themeDark
            && settings.transparency == AppTheme.liquidGlass.defaultTransparency && settings.density == .regular
            && !settings.colorBlindStatus
    }

    // MARK: Look

    private var lookCard: some View {
        SettingsCard {
            SettingsCardRow("Accent") {
                AccentSwatches()
            }
            SettingsCardRow("Mode", detail: settings.theme.isDarkOnly ? "\(settings.theme.title) is always dark." : nil) {
                // Aurora and Graphite show Dark, which they always use.
                Picker("Mode", selection: Binding(get: { settings.resolvedAppearance }, set: { settings.appearance = $0 })) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(settings.theme.isDarkOnly)
            }
            if !settings.theme.isDarkOnly {
                SettingsCardRow("In Dark mode use", detail: "\(settings.theme.title) has a dark variant; or switch theme at night.") {
                    Picker("In Dark mode use", selection: $settings.darkTheme) {
                        ForEach(DarkThemeChoice.allCases) { Text($0.title(for: settings.theme)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsCardRow("Transparency") {
                HStack(spacing: 8) {
                    Text("Solid").font(.system(size: 11)).foregroundStyle(PeekTheme.muted)
                    Slider(value: Binding(get: { transparency ?? settings.transparency }, set: { transparency = $0 }),
                           in: 0...1, onEditingChanged: { editing in
                        if !editing, let value = transparency {
                            settings.transparency = (value * 20).rounded() / 20
                            transparency = nil
                        }
                    })
                    .labelsHidden()
                    .frame(width: 150)
                    .accessibilityLabel("Transparency")
                    Text("Clear").font(.system(size: 11)).foregroundStyle(PeekTheme.muted)
                }
            }
            SettingsCardRow("Density", detail: "Row height and padding across MacPeek.") {
                Picker("Density", selection: $settings.density) {
                    ForEach(Density.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            SettingsCardRow("Colour-blind safe status", detail: "Calm, busy, critical and info in colours that stay apart for everyone.",
                            last: true) {
                HStack(spacing: 10) {
                    StatusSwatches()
                    Toggle("Colour-blind safe status", isOn: $settings.colorBlindStatus)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
        }
    }

    // MARK: Menu bar

    private var style: Binding<MenuBarStyle> { $settings.menuBarStyle }

    private var previewMetrics: [MenuBarMetric] {
        settings.menuBarMetrics.isEmpty ? [.cpu, .memory, .network, .temperature] : settings.menuBarMetrics
    }

    private var menuBarCard: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Menu-bar look").font(.system(size: 13))
                Picker("Menu-bar look", selection: style.look) {
                    ForEach(MenuBarStyle.Look.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .controlSize(.regular)
                MenuBarPreview(metrics: previewMetrics, style: settings.menuBarStyle,
                               sample: monitor.latest ?? MenuBarSettingsPane.sample,
                               trend: monitor.cpuTrend.count > 1 ? monitor.cpuTrend : MenuBarSettingsPane.sampleTrend)
                Text(settings.menuBarStyle.look.detail + (settings.menuBarMetrics.isEmpty ? " Example readings: turn yours on in Menu Bar." : ""))
                    .font(.system(size: 11.5))
                    .foregroundStyle(PeekTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(PeekTheme.hairline).frame(height: 1) }
            SettingsCardRow("Menu bar follows app accent",
                            detail: settings.menuBarStyle.followsAppAccent ? nil : "Uses the colour chosen in Menu Bar.") {
                Toggle("Menu bar follows app accent", isOn: style.followsAppAccent)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow("Readings, trend line, text and icon", last: true) {
                Button("Menu Bar Settings…") { window.pane = .menuBar }
            }
        }
    }
}

// MARK: - Theme gallery

private struct ThemeGallery: View {
    @Binding var selection: AppTheme

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppTheme.allCases) { theme in
                let selected = selection == theme
                Button { selection = theme } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        ThemeThumbnail(theme: theme)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(theme.title).font(.system(size: 12.5, weight: .semibold))
                            Text(theme.shortCaption)
                                .font(.system(size: 11))
                                .foregroundStyle(theme == .liquidGlass ? PeekTheme.pillText : PeekTheme.muted)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PeekTheme.card, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(selected ? PeekTheme.accent : PeekTheme.border, lineWidth: selected ? 2 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(theme.caption)
                .accessibilityLabel("\(theme.title) theme. \(theme.caption)")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// A miniature of a theme's popover: header, two tiles and a footer bar, in its own colours.
private struct ThemeThumbnail: View {
    let theme: AppTheme

    var body: some View {
        ZStack {
            background
            VStack(spacing: 5) {
                block(header).frame(height: 13)
                HStack(spacing: 5) {
                    block(tileA, stroke: tileStroke).frame(maxWidth: .infinity)
                    if theme == .bento {
                        VStack(spacing: 5) {
                            block(Color(hex: 0xFDE3C8))
                            block(Color(hex: 0xD6F0E2))
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        block(tileB).frame(maxWidth: .infinity)
                    }
                }
                footer.frame(height: 16)
            }
            .padding(8)
        }
        .frame(height: 92)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.black.opacity(0.08)))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var background: some View {
        switch theme {
        case .liquidGlass:
            LinearGradient(colors: [Color(hex: 0xA9C4FF), Color(hex: 0xF7C2DA), Color(hex: 0xC7F3E6)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .bento: Color(hex: 0xFBF9F4)
        case .aurora:
            LinearGradient(colors: [Color(hex: 0x3B1D6E), Color(hex: 0x07080F), Color(hex: 0x0E4A63)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .graphite: Color(hex: 0x121316)
        }
    }

    private var header: Color {
        switch theme {
        case .liquidGlass: return .white.opacity(0.8)
        case .bento: return Color(hex: 0xECE5D6)
        case .aurora: return .white.opacity(0.12)
        case .graphite: return Color(hex: 0x1D1F23)
        }
    }

    private var tileA: Color {
        switch theme {
        case .liquidGlass: return .white.opacity(0.75)
        case .bento: return Color(hex: 0xD9E4FF)
        case .aurora: return .white.opacity(0.09)
        case .graphite: return Color(hex: 0x181A1E)
        }
    }

    private var tileB: Color { theme == .graphite ? Color(hex: 0x181A1E) : tileA }

    private var tileStroke: Color? {
        switch theme {
        case .aurora: return Color(hex: 0xFF5FA2)
        case .graphite: return Color(hex: 0x2DD4BF)
        default: return nil
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch theme {
        case .liquidGlass: block(.white.opacity(0.75))
        case .bento: block(Color(hex: 0x1D1B16))
        case .aurora:
            RoundedRectangle(cornerRadius: 5)
                .fill(LinearGradient(colors: [Color(hex: 0xFF5FA2), Color(hex: 0x36D6FF)], startPoint: .leading, endPoint: .trailing))
        case .graphite: block(Color(hex: 0x181A1E), stroke: Color(hex: 0x26282D))
        }
    }

    private func block(_ color: Color, stroke: Color? = nil) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(color)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(stroke ?? .clear))
    }
}

// MARK: - Accent and status swatches

private struct AccentSwatches: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 8) {
            ForEach(settings.theme.accents) { accent in
                swatch(accent, selected: settings.accentID == accent.id) { settings.accentID = accent.id }
            }
            if settings.accentID == "custom" {
                swatch(.custom(settings.customAccent), selected: true) {}
            }
            Button("Custom…") {
                AccentColorPanel.shared.open(initial: settings.customAccent) { hex in
                    settings.customAccent = hex
                    settings.accentID = "custom"
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(PeekTheme.pillText)
            .fixedSize()
            .padding(.leading, 2)
        }
        .fixedSize()
    }

    private func swatch(_ accent: ThemeAccent, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(fill(accent))
                .frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.12)))
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? PeekTheme.accent : .clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(accent.name)
        .accessibilityLabel("\(accent.name) accent")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func fill(_ accent: ThemeAccent) -> AnyShapeStyle {
        if accent.swatch == .multicolour {
            return AnyShapeStyle(AngularGradient(colors: accent.swatchColors, center: .center))
        }
        if let tile = accent.tile {
            // Bento's two tones, split on the diagonal.
            return AnyShapeStyle(LinearGradient(stops: [.init(color: Color(hex: tile), location: 0.5),
                                                        .init(color: Color(hex: accent.light), location: 0.5)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        let colors = accent.swatchColors
        if colors.count > 1 {
            return AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        return AnyShapeStyle(colors[0])
    }
}

private struct StatusSwatches: View {
    var body: some View {
        HStack(spacing: 4) {
            swatch(PeekTheme.green, "Calm")
            swatch(PeekTheme.amber, "Busy")
            swatch(PeekTheme.red, "Critical")
            swatch(PeekTheme.info, "Info")
        }
        .accessibilityElement(children: .combine)
    }

    private func swatch(_ color: Color, _ name: String) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 14, height: 14).help(name).accessibilityLabel(name)
    }
}

/// Opens the system colour panel for "Custom…" and reports colours as they are picked, a moment after the last change.
@MainActor
final class AccentColorPanel: NSObject {
    static let shared = AccentColorPanel()
    private var onChange: ((UInt32) -> Void)?
    private var pending: DispatchWorkItem?

    func open(initial: UInt32, onChange: @escaping (UInt32) -> Void) {
        self.onChange = onChange
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = initial.nsColor
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.isContinuous = true
        panel.orderFront(nil)
    }

    @objc private func colorChanged(_ panel: NSColorPanel) {
        let hex = panel.color.hexValue
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange?(hex) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }
}

// MARK: - Card layout

/// An upper-case label above a group, as in the mock-ups ("THEME").
struct SettingsCaps: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(PeekTheme.muted)
            .padding(.leading, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A rounded card of rows.
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.peekDensity) private var density

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 16)
            .padding(.vertical, 4 * density.scale)
            .background(PeekTheme.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(PeekTheme.border))
    }
}

/// A row of a `SettingsCard`: title (and a muted line under it) on the left, the control on the right.
struct SettingsCardRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    var last = false
    @ViewBuilder let control: Control
    @Environment(\.peekDensity) private var density

    init(_ title: String, detail: String? = nil, last: Bool = false, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.last = last
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(PeekTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, 9 * density.scale)
        .frame(minHeight: 40 * density.scale)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(PeekTheme.hairline).frame(height: 1) }
        }
        .accessibilityElement(children: .contain)
    }
}
#endif
