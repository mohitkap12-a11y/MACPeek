#if os(macOS)
import SwiftUI

/// The Settings window: a sidebar of panes on the left, the chosen pane on the right. Both use MacPeek's own colours
/// in every appearance, like the popover.
struct SettingsWindowView: View {
    @EnvironmentObject private var window: SettingsWindowController
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar()
                .frame(width: 224)
            Rectangle().fill(PeekTheme.border).frame(width: 1)
            SettingsDetail(pane: window.pane)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: SettingsWindowController.minimumSize.width, minHeight: SettingsWindowController.minimumSize.height)
        .background(PeekTheme.ground)
        .preferredColorScheme(settings.appearance.colorScheme)
        .tint(PeekTheme.accent)
    }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
    @EnvironmentObject private var window: SettingsWindowController
    @EnvironmentObject private var remote: RemoteManagementController
    @State private var query = ""

    private var panes: [SettingsPane] { SettingsPane.allCases.filter { $0.matches(query) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Room for the window's close, minimise and zoom buttons, which sit over the sidebar.
            Color.clear.frame(height: 40)
            SidebarSearchField(text: $query)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(panes) { pane in
                        SidebarRow(pane: pane, selected: window.pane == pane, badge: badge(for: pane)) {
                            window.pane = pane
                        }
                    }
                    if panes.isEmpty {
                        Text("No settings match “\(query)”.")
                            .font(.system(size: 12))
                            .foregroundStyle(PeekTheme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 10)
            }
            Spacer(minLength: 0)
            SidebarFooter()
        }
        .background(PeekTheme.card.opacity(0.55))
    }

    private func badge(for pane: SettingsPane) -> String? {
        pane == .remote && remote.isEnabled ? "On" : nil
    }
}

private struct SidebarSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(PeekTheme.muted)
                .accessibilityHidden(true)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(PeekTheme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(PeekTheme.card, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(PeekTheme.border))
    }
}

private struct SidebarRow: View {
    let pane: SettingsPane
    let selected: Bool
    let badge: String?
    let action: () -> Void
    @State private var hovering = false
    /// Readable on the accent in both appearances (the dark accent is a light indigo).
    private static let onAccent = Color(light: 0xFFFFFF, dark: 0x16163A)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? Self.onAccent : Color.primary.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(selected ? PeekTheme.accent : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
                Text(pane.sidebarTitle)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? PeekTheme.pillText : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(PeekTheme.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(PeekTheme.green.opacity(0.14), in: Capsule())
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBackground, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(pane.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var rowBackground: Color {
        if selected { return PeekTheme.pillBackground }
        return hovering ? Color.primary.opacity(0.05) : .clear
    }
}

private struct SidebarFooter: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development build"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PeekTheme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("MacPeek").font(.system(size: 12, weight: .semibold))
                Text("Version \(version)").font(.system(size: 11)).foregroundStyle(PeekTheme.muted)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(PeekTheme.border).frame(height: 1) }
    }
}

// MARK: - Detail

private struct SettingsDetail: View {
    let pane: SettingsPane
    @EnvironmentObject private var remote: RemoteManagementController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(pane.title)
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(PeekTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            .padding(.top, 34)
            .padding(.bottom, 6)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .id(pane)
    }

    private var subtitle: String {
        pane == .remote && remote.isEnabled ? "\(pane.subtitle) \(remote.statusText)." : pane.subtitle
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
        case .general: GeneralSettingsPane()
        case .menuBar: MenuBarSettingsPane()
        case .utilities: UtilitiesSettingsPane()
        case .alerts: AlertsSettingsPane()
        case .history: HistorySettingsPane()
        case .processes: ProcessesSettingsPane()
        case .remote: RemoteManagementView()
        case .updates: UpdatesSettingsPane()
        case .privacy: PrivacySettingsPane()
        }
    }
}

// MARK: - Shared pieces

extension View {
    /// The grouped form style every pane uses: MacPeek's background, cards in MacPeek's card colour, a readable width.
    func settingsForm() -> some View {
        self.formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(PeekTheme.ground)
            .padding(.horizontal, 8)
    }
}

/// A footnote under a section of a Settings pane.
struct SettingsFootnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(PeekTheme.muted)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row that opens another screen: label, optional value, chevron.
struct SettingsNavRow: View {
    let title: String
    var detail: String? = nil
    var symbol = "chevron.right"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                if let detail { Text(detail).foregroundStyle(PeekTheme.muted).monospacedDigit() }
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
#endif
