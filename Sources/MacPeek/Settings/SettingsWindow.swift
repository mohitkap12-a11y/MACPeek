#if os(macOS)
import AppKit
import SwiftUI
import Combine
import LookKit
import PeekKit
import HomeKit
import ControlKit
import MacPeekCore
import VitalsKit

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, menuBar, home, peeks, alerts, history, shortcuts, ai, remote, privacy, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .menuBar: return "Menu bar"
        case .home: return "Home"
        case .peeks: return "Peeks"
        case .alerts: return "Alerts"
        case .history: return "History"
        case .shortcuts: return "Shortcuts"
        case .ai: return "AI & MCP"
        case .remote: return "Remote"
        case .privacy: return "Privacy"
        case .about: return "About"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintpalette"
        case .menuBar: return "menubar.rectangle"
        case .home: return "square.grid.2x2"
        case .peeks: return "puzzlepiece.extension"
        case .alerts: return "bell.badge"
        case .history: return "chart.xyaxis.line"
        case .shortcuts: return "command"
        case .ai: return "sparkles"
        case .remote: return "iphone.and.arrow.forward"
        case .privacy: return "hand.raised"
        case .about: return "info.circle"
        }
    }

    /// The sidebar's groups.
    static let groups: [(String, [SettingsPane])] = [
        ("", [.general, .appearance, .menuBar, .home]),
        ("Platform", [.peeks, .ai, .shortcuts]),
        ("Monitoring", [.alerts, .history]),
        ("", [.remote, .privacy, .about]),
    ]
}

/// The Settings window (⌘, from anywhere in MacPeek). Replaces the old in-popover form.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, ObservableObject {
    @Published var pane: SettingsPane = .general
    private var window: NSWindow?
    private let makeContent: (SettingsWindowController) -> AnyView
    private let settings: AppSettings
    private var observers: Set<AnyCancellable> = []
    /// Opens a popover screen (Recent alerts, History, Remote management).
    var showInPopover: (Route) -> Void = { _ in }

    init(settings: AppSettings, makeContent: @escaping (SettingsWindowController) -> AnyView) {
        self.settings = settings
        self.makeContent = makeContent
        super.init()
        settings.$look.sink { [weak self] look in
            self?.window?.appearance = AppearanceResolution(look: look).nsAppearance
        }
        .store(in: &observers)
    }

    func show(_ pane: SettingsPane? = nil) {
        if let pane { self.pane = pane }
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "MacPeek Settings"
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 700, height: 460)
            window.contentViewController = NSHostingController(rootView: makeContent(self))
            window.appearance = settings.appearance.nsAppearance
            window.delegate = self
            window.setFrameAutosaveName("MacPeekSettings")
            if !window.setFrameUsingName("MacPeekSettings") { window.center() }
            self.window = window
        }
        // A menu-bar app is an accessory: become a regular app while Settings is open, so it has a Dock icon and ⌘-Tab.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

struct SettingsWindowView: View {
    @ObservedObject var controller: SettingsWindowController
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { controller.pane }, set: { if let pane = $0 { controller.pane = pane } })) {
                ForEach(Array(SettingsPane.groups.enumerated()), id: \.offset) { _, group in
                    Section(group.0) {
                        ForEach(group.1) { pane in
                            Label(pane.title, systemImage: pane.icon).tag(pane)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(controller.pane.title).font(.system(size: 22, weight: .bold))
                    pane
                }
                .padding(24)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .themedGround()
        }
        .tint(PeekTheme.accent)
        .preferredColorScheme(settings.appearance.colorScheme)
        .id(settings.lookVersion)
    }

    @ViewBuilder private var pane: some View {
        switch controller.pane {
        case .general: GeneralPane()
        case .appearance: AppearancePane()
        case .menuBar: MenuBarPane()
        case .home: HomePane()
        case .peeks: PeeksPane()
        case .alerts: Form { AlertSettingsSection(openAlerts: { controller.showInPopover(.alerts) }) }.formStyle(.grouped).settingsForm()
        case .history: HistoryPane(open: { controller.showInPopover(.history) })
        case .shortcuts: ShortcutsPane()
        case .ai: AIPane()
        case .remote: RemotePane(open: { controller.showInPopover(.remote) })
        case .privacy: PrivacyPane()
        case .about: AboutPane()
        }
    }
}

private extension View {
    /// A grouped form inside the scrolling pane: no own scroll, MacPeek's background.
    func settingsForm() -> some View {
        self.scrollContentBackground(.hidden).scrollDisabled(true).frame(minHeight: 200).padding(.horizontal, -20)
    }
}

/// A titled group in a pane: a caption, then a themed card.
struct SettingsGroup<Content: View>: View {
    let title: String
    var footnote: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { SectionLabel(text: title.uppercased()) }
            VStack(alignment: .leading, spacing: 10) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .themedCard(radius: 12, padding: 14)
            if let footnote {
                Text(footnote).font(.caption).foregroundStyle(PeekTheme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - General

private struct GeneralPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var updater: UpdaterService

    var body: some View {
        SettingsGroup(title: "Startup") {
            Toggle("Launch at login", isOn: Binding(get: { settings.launchAtLogin }, set: settings.setLaunchAtLogin))
            if let error = settings.launchAtLoginError { Text(error).font(.caption).foregroundStyle(PeekTheme.amber) }
        }
        SettingsGroup(title: "Refresh", footnote: "Open screens and Home widgets refresh at this pace. Nothing refreshes while MacPeek is closed, except alerts and history.") {
            Picker("Refresh every", selection: $settings.refreshInterval) {
                ForEach(AppSettings.refreshChoices, id: \.self) { Text("\(Int($0)) s").tag($0) }
            }
            .pickerStyle(.segmented)
        }
        SettingsGroup(title: "Behavior", footnote: "MacPeek always asks a process to quit gracefully first. Force kill is a separate, explicit step.") {
            Toggle("Group app helper processes", isOn: $settings.groupAppHelpers)
            Toggle("Confirm before quitting a process or freeing a port", isOn: $settings.confirmBeforeKill)
            Toggle("Show a notification after a kill", isOn: $settings.showNotifications)
        }
        SettingsGroup(title: "Updates") {
            if updater.isAvailable {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                HStack {
                    Button("Check for Updates…") { updater.checkForUpdates() }.disabled(!updater.canCheckForUpdates)
                    if updater.receivesPreviewBuilds {
                        Button("Back to stable") { updater.stopPreviewBuilds() }
                    }
                }
            } else {
                Text("Updates come with the downloaded release. This build has no update key.").font(.caption).foregroundStyle(PeekTheme.muted)
            }
        }
    }
}

// MARK: - Appearance

private struct AppearancePane: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SettingsGroup(title: "Theme") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(ThemeID.allCases) { theme in
                    ThemeCard(theme: theme, selected: settings.look.theme == theme) { settings.look.theme = theme }
                }
            }
            Text(settings.look.theme.summary).font(.caption).foregroundStyle(PeekTheme.muted)
        }
        SettingsGroup(title: "Accent") {
            HStack(spacing: 10) {
                ForEach(settings.look.theme.accents) { accent in
                    let selected = settings.look.accent.id == accent.id
                    Button { try? settings.look.setAccent(accent.id) } label: {
                        Circle()
                            .fill(LinearGradient(colors: [accent.color.color, (accent.end ?? accent.color).color],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(.white.opacity(selected ? 0.9 : 0), lineWidth: 2))
                            .overlay(Circle().strokeBorder(accent.color.color, lineWidth: selected ? 1 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .help(accent.name)
                    .accessibilityLabel(accent.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        SettingsGroup(title: "Light and dark", footnote: settings.look.theme.isDark ? "\(settings.look.theme.title) is always dark." : nil) {
            Picker("Appearance", selection: $settings.look.mode) {
                ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(settings.look.theme.isDark)
            if !settings.look.theme.isDark {
                Picker("In dark mode use", selection: $settings.look.darkTheme) {
                    ForEach(DarkThemeChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        }
        SettingsGroup(title: "Surface") {
            if settings.look.theme == .glass || settings.look.theme == .aurora {
                HStack {
                    Text("Transparency")
                    Slider(value: $settings.look.transparency, in: 0...1)
                }
            }
            Picker("Density", selection: $settings.look.density) {
                ForEach(Density.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Status colours", selection: $settings.look.statusPalette) {
                ForEach(StatusPalette.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            HStack(spacing: 14) {
                ForEach([("Good", PeekTheme.green), ("Warning", PeekTheme.amber), ("Critical", PeekTheme.red)], id: \.0) { item in
                    HStack(spacing: 5) { LegendDot(color: item.1, size: 10); Text(item.0).font(.caption) }
                }
            }
        }
    }
}

private struct ThemeCard: View {
    let theme: ThemeID
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let light = theme.palette(dark: theme.isDark)
        let accent = theme.defaultAccent
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(light.ground.color)
                    if theme == .aurora {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(LinearGradient(colors: [accent.color.color.opacity(0.45), .clear, (accent.end ?? accent.color).color.opacity(0.4)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 6).fill(theme == .bento ? (accent.tile ?? accent.color).color : light.card.color)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(light.cardBorder.color))
                            .overlay(alignment: .bottomLeading) {
                                Capsule().fill(accent.color.color).frame(width: 22, height: 4).padding(6)
                            }
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 6).fill(light.card.color)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(light.cardBorder.color))
                            RoundedRectangle(cornerRadius: 6).fill(light.card.color)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(light.cardBorder.color))
                        }
                    }
                    .padding(8)
                }
                .frame(height: 74)
                Text(theme.title).font(.system(size: 12, weight: .semibold))
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? PeekTheme.accentTile : .clear))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? PeekTheme.accent : PeekTheme.border, lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Menu bar

private struct MenuBarPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var monitor: VitalsMonitor

    var body: some View {
        SettingsGroup(title: "Readout", footnote: settings.menuBarMetrics.isEmpty
                      ? "Show live readings next to MacPeek's icon. Off by default."
                      : "Updates every \(Int(min(settings.refreshInterval, VitalsMonitor.tickSeconds))) s. If the readings disappear, macOS hid them because the menu bar is full.") {
            ForEach(MenuBarMetric.allCases) { metric in
                Toggle(metric.title, isOn: Binding(
                    get: { settings.menuBarMetrics.contains(metric) },
                    set: { on in
                        var metrics = settings.menuBarMetrics.filter { $0 != metric }
                        if on { metrics.append(metric) }
                        settings.menuBarMetrics = MenuBarMetric.allCases.filter { metrics.contains($0) }
                    }))
            }
            if !settings.menuBarMetrics.isEmpty {
                Toggle("Show MacPeek's icon too", isOn: $settings.menuBarShowsIcon)
            }
        }
        SettingsGroup(title: "Style") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                ForEach(MenuBarLook.allCases, id: \.self) { look in
                    let selected = settings.look.menuBarLook == look
                    Button { settings.look.menuBarLook = look } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(nsImage: MenuBarController.preview(look: look, settings: settings.look))
                                .frame(maxWidth: .infinity, minHeight: 26)
                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            Text(look.title).font(.system(size: 11.5, weight: .medium))
                        }
                        .padding(8)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? PeekTheme.accent : PeekTheme.border, lineWidth: selected ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Toggle("Use the theme's accent colour", isOn: $settings.look.menuBarFollowsAccent)
        }
    }
}

// MARK: - Home

private struct HomePane: View {
    @EnvironmentObject private var home: HomeModel
    @State private var adding = false

    var body: some View {
        SettingsGroup(title: "Layout", footnote: "Drag widgets to move them; use a widget's size badge to resize. The same layout shows in the menu-bar popover, and agents can change it with the home_* tools.") {
            HStack {
                Button { adding = true } label: { Label("Add widget", systemImage: "plus") }
                Button("Tidy up") { home.compact() }.help("Close the gaps")
                Spacer()
                Button("Reset to standard", role: .destructive) { home.reset() }
            }
            HomeGrid(width: 356)
                .frame(width: 356)
                .padding(10)
                .themedGround()
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $adding) { WidgetGallery() }
        .onAppear {
            home.isEditing = true
            home.start()
        }
        .onDisappear {
            home.isEditing = false
            home.stop()
        }
    }
}

// MARK: - Peeks

private struct PeeksPane: View {
    @EnvironmentObject private var peeks: PeekController
    @EnvironmentObject private var registry: UtilityRegistry
    @State private var logPeek: InstalledPeek?

    var body: some View {
        SettingsGroup(title: "Build with AI", footnote: "MacPeek's MCP server gives your agent peek_scaffold, peek_validate, peek_preview and peek_install. A new peek asks for review here before it runs.") {
            Text("Ask Claude Code, Codex or Cursor for the peek you want. For example:").font(.callout)
            CopyableCommand(text: "Build me a MacPeek peek that shows my Homebrew packages with updates and an Upgrade button. Use the macpeek tools to scaffold, preview and install it.")
            HStack(spacing: 8) {
                Text("Or start one yourself:").font(.callout)
                CopyableCommand(text: "macpeek peek new my-peek")
            }
            Link("Guide: building peeks", destination: URL(string: "https://macpeek.app/docs/plugins")!)
        }
        SettingsGroup(title: "Installed peeks") {
            if peeks.installed.isEmpty {
                Text("No peeks installed yet. Build one with an agent, or browse the gallery.").font(.callout).foregroundStyle(PeekTheme.muted)
            }
            ForEach(peeks.installed) { peek in
                InstalledPeekRow(peek: peek, showLog: { logPeek = peek })
                if peek.id != peeks.installed.last?.id { Divider() }
            }
            HStack {
                Button("Install from folder…") { peeks.installFromFolder() }
                Link("Browse the gallery", destination: URL(string: "https://macpeek.app/plugins")!)
            }
        }
        SettingsGroup(title: "Gallery", footnote: "Every gallery peek was reviewed, and is pinned to the SHA-256 of the reviewed package: MacPeek refuses a download that doesn't match.") {
            if let error = peeks.galleryError {
                Text(error).font(.callout).foregroundStyle(PeekTheme.muted)
            } else if peeks.gallery.isEmpty {
                ProgressView().controlSize(.small)
            }
            ForEach(peeks.gallery) { entry in
                let installed = peeks.installed.first { $0.id == entry.id }
                HStack(spacing: 10) {
                    Image(systemName: entry.icon).foregroundStyle(PeekTheme.accent).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name).font(.system(size: 12.5, weight: .semibold))
                        Text("\(entry.summary) · \(entry.author)").font(.caption).foregroundStyle(PeekTheme.muted).lineLimit(1)
                    }
                    Spacer()
                    if peeks.galleryInstalling == entry.id {
                        ProgressView().controlSize(.small)
                    } else if let installed, installed.manifest.version == entry.version {
                        Text("Installed").font(.caption).foregroundStyle(PeekTheme.muted)
                    } else {
                        Button(installed == nil ? "Get" : "Update") { Task { await peeks.installFromGallery(entry) } }
                            .controlSize(.small)
                    }
                }
            }
        }
        .task { await peeks.loadGallery() }
        SettingsGroup(title: "Built-in peeks", footnote: "A peek that is off does no work: no widget, no screen, no agent tools.") {
            ForEach(BuiltinPeeks.all.filter { $0.id != BuiltinPeeks.systemID }, id: \.id) { manifest in
                Toggle(isOn: Binding(
                    get: { peeks.isBuiltinEnabled(manifest.id) && (registry.anyModule(for: manifest.id) == nil || registry.isEnabled(manifest.id)) },
                    set: { on in
                        peeks.setBuiltin(manifest.id, enabled: on)
                        if registry.anyModule(for: manifest.id) != nil { registry.setEnabled(manifest.id, on) }
                    })) {
                    Label { VStack(alignment: .leading, spacing: 0) {
                        Text(manifest.name)
                        Text(manifest.summary).font(.caption).foregroundStyle(PeekTheme.muted)
                    } } icon: { Image(systemName: manifest.icon).foregroundStyle(PeekTheme.accent) }
                }
            }
        }
        .sheet(item: $logPeek) { peek in PeekLogView(peek: peek) }
    }
}

private struct InstalledPeekRow: View {
    let peek: InstalledPeek
    let showLog: () -> Void
    @EnvironmentObject private var peeks: PeekController
    @State private var confirmingRemove = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: peek.manifest.icon).font(.system(size: 18)).foregroundStyle(PeekTheme.accent).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(peek.manifest.name).font(.system(size: 13, weight: .semibold))
                        if peek.record.verified {
                            Label("Verified", systemImage: "checkmark.seal.fill").labelStyle(.titleAndIcon)
                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(PeekTheme.green)
                                .help("Installed from the MacPeek gallery and matches its reviewed SHA-256.")
                        }
                    }
                    Text("\(peek.manifest.author ?? "Unknown author") · v\(peek.manifest.version) · \(peek.record.source == .gallery ? "Gallery" : "Local")")
                        .font(.caption).foregroundStyle(PeekTheme.muted)
                }
                Spacer()
                if peek.needsApproval {
                    Button("Review & enable") { peeks.approve(peek.id) }.buttonStyle(.borderedProminent).controlSize(.small)
                } else {
                    Toggle("", isOn: Binding(get: { peek.record.enabled }, set: { peeks.setEnabled(peek.id, $0) }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                }
                Menu {
                    Button("Show log…", action: showLog)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([peek.folder]) }
                    if let home = peek.manifest.homepage, let url = URL(string: home) { Link("Homepage", destination: url) }
                    Divider()
                    Button("Uninstall…", role: .destructive) { confirmingRemove = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            let permissions = peek.needsApproval ? peek.pendingPermissions : (peek.record.approved ?? peek.manifest.permissions)
            if !permissions.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(peek.needsApproval ? "Asks for:" : "Allowed:").font(.caption.weight(.semibold)).foregroundStyle(PeekTheme.muted)
                    ForEach(permissions.descriptions, id: \.self) { Text("• " + $0).font(.caption) }
                }
                .padding(.leading, 36)
            }
        }
        .confirmationDialog("Uninstall \(peek.manifest.name)?", isPresented: $confirmingRemove) {
            Button("Uninstall", role: .destructive) { peeks.uninstall(peek.id) }
        } message: {
            Text("Its widgets leave Home and its folder is deleted, with the data it kept.")
        }
    }
}

private struct PeekLogView: View {
    let peek: InstalledPeek
    @EnvironmentObject private var peeks: PeekController
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(peek.manifest.name) log").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            ScrollView {
                Text(lines.isEmpty ? "Nothing logged since MacPeek started." : lines.joined(separator: "\n"))
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(width: 520, height: 360)
        .task { lines = await peeks.log(for: peek.id) }
    }
}

/// A command or prompt in a monospaced box with a Copy button.
struct CopyableCommand: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(PeekTheme.track, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - AI & MCP

private struct AIPane: View {
    @EnvironmentObject private var peeks: PeekController

    var body: some View {
        SettingsGroup(title: "MCP server", footnote: "Agents connect through the macpeek command, which talks to MacPeek over a private socket only your user account can open. Nothing listens on the network.") {
            Toggle("Let AI agents use MacPeek", isOn: Binding(
                get: { peeks.policy.enabled },
                set: { on in
                    peeks.policy.enabled = on
                    if on { peeks.startServer() } else { peeks.stopServer() }
                }))
            HStack(spacing: 6) {
                Circle().fill(peeks.serverError == nil && peeks.policy.enabled ? PeekTheme.green : PeekTheme.muted).frame(width: 8, height: 8)
                Text(peeks.serverError ?? (peeks.policy.enabled
                    ? (peeks.connectedClients == 1 ? "Running · 1 agent connected" : "Running · \(peeks.connectedClients) agents connected")
                    : "Off"))
                    .font(.caption).foregroundStyle(PeekTheme.muted)
            }
        }
        SettingsGroup(title: "Permissions", footnote: "“Ask” shows a dialog naming the agent and exactly what it wants to do, every time.") {
            ForEach(ToolGroup.allCases, id: \.self) { group in
                Picker(group.title, selection: Binding(
                    get: { peeks.policy.modes[group] ?? ControlPolicy.defaultModes[group] ?? .ask },
                    set: { peeks.policy.modes[group] = $0 })) {
                    ForEach(ControlPolicy.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!peeks.policy.enabled)
            }
        }
        SettingsGroup(title: "Connect an agent") {
            HStack {
                Text(peeks.isCLIInstalled ? "macpeek is installed in ~/.local/bin." : "Install the macpeek command first (no admin password needed).")
                    .font(.callout)
                Spacer()
                Button(peeks.isCLIInstalled ? "Reinstall" : "Install macpeek") { peeks.installCLI() }
            }
            Text("Claude Code").font(.caption.weight(.semibold))
            CopyableCommand(text: "claude mcp add macpeek -- ~/.local/bin/macpeek mcp")
            Text("Codex").font(.caption.weight(.semibold))
            CopyableCommand(text: "codex mcp add macpeek -- ~/.local/bin/macpeek mcp")
            Text("Cursor and others").font(.caption.weight(.semibold))
            CopyableCommand(text: "~/.local/bin/macpeek setup cursor")
            Link("MCP reference", destination: URL(string: "https://macpeek.app/docs/mcp")!)
        }
        SettingsGroup(title: "Activity") {
            if peeks.activityEntries.isEmpty {
                Text("No agent has used MacPeek yet.").font(.callout).foregroundStyle(PeekTheme.muted)
            }
            ForEach(peeks.activityEntries.prefix(30)) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: icon(entry.outcome)).foregroundStyle(color(entry.outcome)).frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(entry.client) · \(entry.tool)").font(.system(size: 12, weight: .medium))
                        Text(entry.message).font(.caption).foregroundStyle(PeekTheme.muted).lineLimit(2)
                    }
                    Spacer()
                    Text(entry.date, style: .relative).font(.caption2).foregroundStyle(PeekTheme.muted)
                }
            }
            if !peeks.activityEntries.isEmpty {
                Button("Clear activity") { peeks.activity.clear() }
            }
        }
    }

    private func icon(_ outcome: ControlKit.ActivityLog.Entry.Outcome) -> String {
        switch outcome {
        case .done: return "checkmark.circle.fill"
        case .approved: return "person.crop.circle.badge.checkmark"
        case .declined, .refused: return "hand.raised.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func color(_ outcome: ControlKit.ActivityLog.Entry.Outcome) -> Color {
        switch outcome {
        case .done, .approved: return PeekTheme.green
        case .declined, .refused: return PeekTheme.amber
        case .failed: return PeekTheme.red
        }
    }
}

// MARK: - Shortcuts, History, Remote, Privacy, About

private struct ShortcutsPane: View {
    @EnvironmentObject private var settings: AppSettings
    static let choices = ["⌥⌘M", "⌃⌥M", "⌥⌘P", "⌃⌥⌘M", "⌥Space"]

    var body: some View {
        SettingsGroup(title: "Open MacPeek", footnote: "Works from any app.") {
            Picker("Shortcut", selection: $settings.openShortcut) {
                Text("Off").tag("")
                ForEach(Self.choices, id: \.self) { Text($0).tag($0) }
            }
        }
        SettingsGroup(title: "In MacPeek") {
            ForEach([("⌘K", "Search peeks, widgets and settings"), ("⌘E", "Edit Home"), ("⌘[", "Back"), ("⌘,", "Settings"),
                     ("↑ ↓ Return", "Pick in search")], id: \.0) { item in
                HStack {
                    Text(item.0).font(.system(size: 12, weight: .semibold, design: .rounded)).frame(width: 90, alignment: .leading)
                    Text(item.1).font(.callout)
                }
            }
        }
    }
}

private struct HistoryPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var monitor: VitalsMonitor
    let open: () -> Void
    @State private var confirming = false

    var body: some View {
        SettingsGroup(title: "", footnote: "CPU, memory, network, GPU, temperature and power, averaged every 10 seconds and kept on this Mac for a day. Turning it off deletes it.") {
            Toggle("Keep 24 hours of history", isOn: $settings.historyEnabled)
            if settings.historyEnabled {
                HStack {
                    Button("View history", action: open)
                    Button("Delete history…", role: .destructive) { confirming = true }
                }
            }
        }
        .confirmationDialog("Delete the last 24 hours of history?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete history", role: .destructive) { monitor.clearHistory() }
        } message: {
            Text("This can't be undone. MacPeek starts collecting again straight away.")
        }
    }
}

private struct RemotePane: View {
    @EnvironmentObject private var remote: RemoteManagementController
    let open: () -> Void

    var body: some View {
        SettingsGroup(title: "", footnote: "Off by default. Lets MacPeek Remote, the console app for all your Macs, see this Mac from the devices of your account, and act on it if you allow.") {
            HStack {
                Label(remote.isEnabled ? "Remote management is on" : "Remote management is off",
                      systemImage: remote.isEnabled ? "dot.radiowaves.left.and.right" : "iphone.slash")
                Spacer()
                Button("Open…", action: open)
            }
        }
    }
}

private struct PrivacyPane: View {
    var body: some View {
        SettingsGroup(title: "", footnote: nil) {
            Text("No account, no telemetry. Everything MacPeek shows is worked out on this Mac.").font(.callout)
            Text("The only network use is the update check (which you can turn off), checks you start yourself (NetPeek, DNSPeek, UpdatePeek), peeks you allowed network hosts, and, only if you turn it on, Remote management.")
                .font(.callout).foregroundStyle(PeekTheme.muted)
            Text("Peeks run in their own process, in a sandbox that can't write outside their folder or reach hosts they didn't declare. Agents reach MacPeek only through a socket that only your user account can open.")
                .font(.callout).foregroundStyle(PeekTheme.muted)
        }
    }
}

private struct AboutPane: View {
    var body: some View {
        SettingsGroup(title: "", footnote: "Open source under the MIT License. macOS is a trademark of Apple Inc.; MacPeek is not affiliated with Apple.") {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg").font(.system(size: 30, weight: .semibold)).foregroundStyle(PeekTheme.accentFill)
                VStack(alignment: .leading) {
                    Text("MacPeek").font(.system(size: 18, weight: .bold))
                    Text("Version \(PeekController.appVersion)").font(.caption).foregroundStyle(PeekTheme.muted)
                }
            }
            Link("macpeek.app", destination: URL(string: "https://macpeek.app")!)
            Link("MacPeek on GitHub", destination: SupportLinks.github)
        }
    }
}
#endif
