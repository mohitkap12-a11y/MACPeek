#if os(macOS)
import SwiftUI
import AppKit
import VitalsKit

/// Settings ▸ Menu Bar: which readings sit next to MacPeek's icon, in what order, and how the item looks. A preview
/// on a light and a dark menu bar follows every change.
struct MenuBarSettingsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var monitor: VitalsMonitor

    /// Readings for the preview: live ones while the monitor runs, otherwise typical values (one of them high, so the
    /// colours show).
    static let sample = VitalsSample(time: Date(timeIntervalSince1970: 0), cpu: 0.42, memoryUsed: 0.63,
                                     networkIn: 1.2 * 1024 * 1024, networkOut: 86 * 1024, gpu: 0.78, temperature: 61)
    /// A minute of CPU use for the trend line in previews.
    static let sampleTrend: [Double] = [0.22, 0.30, 0.26, 0.45, 0.33, 0.52, 0.38, 0.41, 0.36, 0.48, 0.40, 0.42]

    private var trend: [Double] { monitor.cpuTrend.count > 1 ? monitor.cpuTrend : Self.sampleTrend }

    private var style: Binding<MenuBarStyle> { $settings.menuBarStyle }

    var body: some View {
        Form {
            Section {
                MenuBarPreview(metrics: settings.menuBarMetrics, style: settings.menuBarStyle,
                               sample: settings.menuBarMetrics.isEmpty ? nil : (monitor.latest ?? Self.sample), trend: trend)
                    .padding(.vertical, 4)
            } footer: {
                SettingsFootnote(settings.menuBarMetrics.isEmpty
                                 ? "Only MacPeek's icon is shown. Turn on readings below to see them next to it."
                                 : "Updates every \(Int(min(settings.refreshInterval, VitalsMonitor.tickSeconds))) seconds. If the item disappears, macOS hid it because the menu bar is full.")
            }

            Section {
                Picker("Look", selection: style.look) {
                    ForEach(MenuBarStyle.Look.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Follow the app’s accent colour", isOn: style.followsAppAccent)
                if settings.menuBarStyle.look.drawsTrend {
                    Toggle("CPU trend line", isOn: style.trendLine)
                }
            } header: {
                Text("Look")
            } footer: {
                SettingsFootnote(settings.menuBarStyle.look.detail + (settings.menuBarStyle.look.usesFineOptions ? "" : " Layout and colour options below apply to Native, Accent, Glow and Traffic."))
            }

            Section {
                PresetGallery(metrics: settings.menuBarMetrics.isEmpty ? [.cpu, .memory] : settings.menuBarMetrics,
                              style: style)
                    .padding(.vertical, 2)
            } header: {
                Text("Presets")
            }

            Section {
                ForEach(orderedMetrics) { metric in
                    MetricRow(metric: metric)
                }
            } header: {
                Text("Readings")
            } footer: {
                SettingsFootnote("Readings appear in the menu bar from left to right in this order, the first one leftmost. Use the arrows to move one.")
            }

            if settings.menuBarStyle.look.usesFineOptions {
            Section {
                Picker("Layout", selection: style.layout) {
                    ForEach(MenuBarStyle.Layout.allCases) { Text($0.title).tag($0) }
                }
                Picker("Meter", selection: style.meter) {
                    ForEach(MenuBarStyle.Meter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Separator", selection: style.separator) {
                    ForEach(MenuBarStyle.Separator.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Spacing", selection: style.spacing) {
                    ForEach(MenuBarStyle.Spacing.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Layout")
            } footer: {
                SettingsFootnote("Meters show CPU, memory, GPU and temperature at a glance. Network shows its rates only.")
            }
            }

            Section {
                Picker("Size", selection: style.textSize) {
                    ForEach(MenuBarStyle.TextSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Typeface", selection: style.typeface) {
                    ForEach(MenuBarStyle.Typeface.allCases) { Text($0.title).tag($0) }
                }
                Picker("Weight", selection: style.weight) {
                    ForEach(MenuBarStyle.Weight.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Text")
            }

            if settings.menuBarStyle.look == .native || showsTint {
            Section {
                if settings.menuBarStyle.look == .native {
                    Picker("Colour", selection: style.colorMode) {
                        ForEach(MenuBarStyle.ColorMode.allCases) { Text($0.title).tag($0) }
                    }
                }
                if showsTint {
                    LabeledContent("Custom colour") {
                        TintSwatches(selection: style.tint)
                    }
                }
            } header: {
                Text("Colour")
            } footer: {
                SettingsFootnote((settings.menuBarStyle.look == .native ? settings.menuBarStyle.colorMode.detail + " " : "")
                                 + "Values turn orange from 70% and red from 90% (85 °C and 95 °C for temperature).")
            }
            }

            Section {
                LabeledContent("Icon") {
                    IconChooser(selection: style.icon)
                }
            } header: {
                Text("Icon")
            } footer: {
                SettingsFootnote(settings.menuBarStyle.icon == .hidden
                                 ? "With no icon, MacPeek's readings open it. With no readings turned on, the MacPeek icon is shown anyway, so you can always find it."
                                 : "While Remote Management is on, the icon carries a small dot.")
            }

            Section {
                HStack {
                    Text("Restore the original look")
                    Spacer()
                    Button("Reset") { settings.menuBarStyle = .default }
                        .disabled(settings.menuBarStyle == .default)
                }
            }
        }
        .settingsForm()
    }

    /// The menu bar's own colour, used when it does not follow the app's accent.
    private var showsTint: Bool {
        let style = settings.menuBarStyle
        guard !style.followsAppAccent else { return false }
        switch style.look {
        case .native: return style.colorMode == .accent
        case .accent, .glow, .terminal: return true
        case .capsule, .traffic, .quiet: return false
        }
    }

    /// Shown readings first, in their menu-bar order, then the others.
    private var orderedMetrics: [MenuBarMetric] {
        settings.menuBarMetrics + MenuBarMetric.allCases.filter { !settings.menuBarMetrics.contains($0) }
    }
}

// MARK: - Preview

/// The item as it will look, on a light and on a dark menu bar.
struct MenuBarPreview: View {
    let metrics: [MenuBarMetric]
    let style: MenuBarStyle
    let sample: VitalsSample?
    var trend: [Double] = []

    var body: some View {
        VStack(spacing: 10) {
            strip(dark: false)
            strip(dark: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metrics.isEmpty ? "Preview: MacPeek's icon" : "Preview: " + MenuBarReadout.spokenText(items))
    }

    private var items: [ReadoutItem] { MenuBarReadout.items(for: metrics, sample: sample) }

    private func strip(dark: Bool) -> some View {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let output = MenuBarRenderer.render(items: items, widest: MenuBarReadout.widestItems(for: metrics), style: style,
                                            remote: false, appearance: appearance, height: 22, allowTemplate: false, trend: trend)
        let foreground = dark ? Color.white : Color.black
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                // Room for the "Light" / "Dark" tag on the left.
                Spacer(minLength: 40)
                Image(nsImage: output.image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: output.width, maxHeight: 22)
                    .padding(.horizontal, 5)
                    .frame(height: 22)
                    .background(foreground.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                Image(systemName: "wifi").font(.system(size: 12, weight: .semibold)).foregroundStyle(foreground.opacity(0.85))
                Text("9:41").font(.system(size: 12.5, weight: .medium)).foregroundStyle(foreground.opacity(0.85))
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(
                LinearGradient(colors: dark ? [Color(white: 0.20), Color(white: 0.15)] : [Color(white: 0.96), Color(white: 0.90)],
                               startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(PeekTheme.border))
            .clipped()
        }
        .overlay(alignment: .leading) {
            Text(dark ? "Dark" : "Light")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(foreground.opacity(0.45))
                .padding(.leading, 10)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Presets

private extension MenuBarStyle {
    /// Presets leave "follow the app's accent" as it is, so they are matched without it.
    var withDefaultAccentFollowing: MenuBarStyle {
        var style = self
        style.followsAppAccent = MenuBarStyle.default.followsAppAccent
        return style
    }
}

private struct PresetGallery: View {
    let metrics: [MenuBarMetric]
    @Binding var style: MenuBarStyle
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 8)], spacing: 8) {
            ForEach(MenuBarPreset.allCases) { preset in
                let selected = MenuBarPreset.matching(style.withDefaultAccentFollowing) == preset
                Button {
                    var chosen = preset.style
                    chosen.followsAppAccent = style.followsAppAccent
                    style = chosen
                } label: {
                    VStack(spacing: 6) {
                        thumbnail(preset.style)
                        Text(preset.title)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? PeekTheme.pillText : Color.primary)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity)
                    .background(selected ? PeekTheme.pillBackground : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? PeekTheme.accent : PeekTheme.border,
                                                                            lineWidth: selected ? 1.5 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(preset.title) preset")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    private func thumbnail(_ style: MenuBarStyle) -> some View {
        let dark = colorScheme == .dark
        let items = MenuBarReadout.items(for: metrics, sample: MenuBarSettingsPane.sample)
        let output = MenuBarRenderer.render(items: items, widest: MenuBarReadout.widestItems(for: metrics), style: style, remote: false,
                                            appearance: NSAppearance(named: dark ? .darkAqua : .aqua), height: 22, allowTemplate: false,
                                            trend: MenuBarSettingsPane.sampleTrend)
        return Image(nsImage: output.image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: 116, maxHeight: 22)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(dark ? Color(white: 0.17) : Color(white: 0.93), in: RoundedRectangle(cornerRadius: 5))
            .accessibilityHidden(true)
    }
}

// MARK: - Readings

private struct MetricRow: View {
    let metric: MenuBarMetric
    @EnvironmentObject private var settings: AppSettings

    private var index: Int? { settings.menuBarMetrics.firstIndex(of: metric) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(index == nil ? PeekTheme.muted : PeekTheme.accent)
                .frame(width: 20)
                .accessibilityHidden(true)
            Toggle(metric.title, isOn: Binding(get: { index != nil }, set: { settings.setMenuBarMetric(metric, on: $0) }))
            if let index {
                HStack(spacing: 2) {
                    moveButton("chevron.up", "Move \(metric.title) up", disabled: index == 0) {
                        settings.moveMenuBarMetric(metric, by: -1)
                    }
                    moveButton("chevron.down", "Move \(metric.title) down", disabled: index == settings.menuBarMetrics.count - 1) {
                        settings.moveMenuBarMetric(metric, by: 1)
                    }
                }
            } else {
                // Keeps the switches lined up whether or not the arrows are shown.
                Color.clear.frame(width: 46, height: 1)
            }
        }
    }

    private func moveButton(_ symbol: String, _ label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).frame(width: 20, height: 20)
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private var symbol: String {
        switch metric {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .network: return "arrow.up.arrow.down"
        case .gpu: return "cube.transparent"
        case .temperature: return "thermometer.medium"
        }
    }
}

// MARK: - Colour and icon choosers

private struct TintSwatches: View {
    @Binding var selection: MenuBarStyle.Tint

    var body: some View {
        HStack(spacing: 7) {
            ForEach(MenuBarStyle.Tint.allCases) { tint in
                let selected = selection == tint
                Button { selection = tint } label: {
                    Circle()
                        .fill(Color(nsColor: MenuBarRenderer.Palette.color(for: tint)))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.12)))
                        .padding(2.5)
                        .overlay(Circle().strokeBorder(selected ? PeekTheme.accent : .clear, lineWidth: 2))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(tint.title)
                .accessibilityLabel(tint.title)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

private struct IconChooser: View {
    @Binding var selection: MenuBarStyle.Icon

    var body: some View {
        HStack(spacing: 6) {
            ForEach(MenuBarStyle.Icon.allCases) { icon in
                let selected = selection == icon
                Button { selection = icon } label: {
                    VStack(spacing: 3) {
                        glyph(icon)
                            .frame(width: 34, height: 26)
                            .background(selected ? PeekTheme.pillBackground : Color.primary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(selected ? PeekTheme.accent : PeekTheme.border, lineWidth: selected ? 1.5 : 1))
                        Text(icon.title).font(.system(size: 10.5)).foregroundStyle(selected ? PeekTheme.pillText : PeekTheme.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(icon.title)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    @ViewBuilder
    private func glyph(_ icon: MenuBarStyle.Icon) -> some View {
        switch icon {
        case .magnifier:
            Image(nsImage: MenuBarController.makeIcon()).renderingMode(.template).foregroundStyle(Color.primary)
        case .hidden:
            Image(systemName: "eye.slash").font(.system(size: 12)).foregroundStyle(PeekTheme.muted)
        default:
            Image(systemName: icon.symbolName ?? "questionmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary)
        }
    }
}
#endif
