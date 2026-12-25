#if os(macOS)
import AppKit
import SwiftUI
import ServiceManagement
import Combine
import VitalsKit
import CleanPeekKit

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { self == .system ? "Auto" : rawValue.capitalized }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Minimal v1 settings, persisted in UserDefaults. Nothing is ever transmitted.
@MainActor
final class AppSettings: ObservableObject {
    static let refreshChoices: [Double] = [1, 2, 5, 10]

    @Published var refreshInterval: Double { didSet { defaults.set(refreshInterval, forKey: "refreshInterval") } }
    @Published var confirmBeforeKill: Bool { didSet { defaults.set(confirmBeforeKill, forKey: "confirmBeforeKill") } }
    @Published var showNotifications: Bool { didSet { defaults.set(showNotifications, forKey: "showNotifications") } }
    @Published var appearance: AppearanceMode {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            applyTheme()
        }
    }
    /// Liquid Glass (the default), Bento, Aurora or Graphite. Choosing one starts it with its own first accent and its
    /// usual transparency.
    @Published var theme: AppTheme {
        didSet {
            defaults.set(theme.rawValue, forKey: "theme")
            guard theme != oldValue else { return }
            accentID = theme.defaultAccent.id
            transparency = theme.defaultTransparency
            applyTheme()
        }
    }
    /// The accent's id in the theme's set, or "custom" for `customAccent`.
    @Published var accentID: String { didSet { defaults.set(accentID, forKey: "theme.accent"); applyTheme() } }
    /// The colour picked with "Custom…", 0xRRGGBB.
    @Published var customAccent: UInt32 {
        didSet { defaults.set(Int(customAccent), forKey: "theme.customAccent"); applyTheme() }
    }
    /// What Liquid Glass and Bento look like in dark appearance.
    @Published var darkTheme: DarkThemeChoice { didSet { defaults.set(darkTheme.rawValue, forKey: "theme.dark"); applyTheme() } }
    /// 0 is solid, 1 is as clear as MacPeek goes.
    @Published var transparency: Double { didSet { defaults.set(transparency, forKey: "theme.transparency"); applyTheme() } }
    @Published var density: Density { didSet { defaults.set(density.rawValue, forKey: "theme.density"); applyTheme() } }
    /// Calm, busy and critical in the Okabe–Ito colours, which stay apart for every kind of colour vision.
    @Published var colorBlindStatus: Bool { didSet { defaults.set(colorBlindStatus, forKey: "theme.colorBlind"); applyTheme() } }
    /// Changes whenever a colour changes, so themed views are built again.
    @Published private(set) var themeIdentity = 0
    /// Alerts (runaway processes, memory growth, pressure, swap, network, heat). On by default; each one can be turned off.
    @Published var alertsEnabled: Bool { didSet { defaults.set(alertsEnabled, forKey: "alerts.enabled") } }
    @Published var alertSettings: AlertSettings {
        didSet { defaults.set(try? JSONEncoder().encode(alertSettings), forKey: "alerts.settings") }
    }
    /// The 24-hour history of CPU, memory, network, GPU and temperature, kept on this Mac.
    /// Incidents are recorded only while Remote management is on (`VitalsMonitor.remoteIsOn`): MacPeek Remote shows them.
    @Published var incidentsEnabled: Bool { didSet { defaults.set(incidentsEnabled, forKey: "incidents.enabled") } }
    @Published var incidentReports: Bool { didSet { defaults.set(incidentReports, forKey: "incidents.reports") } }
    @Published var historyEnabled: Bool { didSet { defaults.set(historyEnabled, forKey: "history.enabled") } }
    /// What the menu-bar readout shows next to the icon. Empty (the default) shows the icon only.
    @Published var menuBarMetrics: [MenuBarMetric] {
        didSet { defaults.set(menuBarMetrics.map(\.rawValue), forKey: "menuBar.metrics") }
    }
    /// How the menu-bar item looks: layout, meters, colours, type, separators, spacing and icon.
    @Published var menuBarStyle: MenuBarStyle {
        didSet { defaults.set(try? JSONEncoder().encode(menuBarStyle), forKey: "menuBar.style") }
    }
    /// Process lists group an app's helper processes (browser tabs, Electron helpers) under the app.
    @Published var groupAppHelpers: Bool { didSet { defaults.set(groupAppHelpers, forKey: "groupAppHelpers") } }
    /// UpdatePeek may install updates that need administrator rights (macOS updates, casks whose installer uses sudo,
    /// npm packages in a root-owned folder), each time with macOS's own password dialog. Off: it shows the command instead.
    @Published var updatePeekAdminInstalls: Bool { didSet { defaults.set(updatePeekAdminInstalls, forKey: "updatePeek.adminInstalls") } }
    /// CleanPeek's scheduled clean of safe items (caches, logs, build files). Off by default.
    @Published var cleanSchedule: CleanSchedule {
        didSet {
            // Turning the schedule on never cleans at once: the first run is one interval later.
            if oldValue.frequency != cleanSchedule.frequency, cleanSchedule.frequency != .off { cleanSchedule.lastRun = Date() }
            defaults.set(try? JSONEncoder().encode(cleanSchedule), forKey: "cleanPeek.schedule")
        }
    }
    @Published private(set) var launchAtLogin: Bool
    @Published var launchAtLoginError: String?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let interval = defaults.double(forKey: "refreshInterval")
        refreshInterval = interval > 0 ? interval : 2
        confirmBeforeKill = defaults.object(forKey: "confirmBeforeKill") as? Bool ?? true
        showNotifications = defaults.object(forKey: "showNotifications") as? Bool ?? true
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        let theme = AppTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .liquidGlass
        self.theme = theme
        accentID = defaults.string(forKey: "theme.accent") ?? theme.defaultAccent.id
        customAccent = (defaults.object(forKey: "theme.customAccent") as? Int).map { UInt32(truncatingIfNeeded: $0) & 0xFFFFFF } ?? 0x3478F6
        darkTheme = DarkThemeChoice(rawValue: defaults.string(forKey: "theme.dark") ?? "") ?? .themeDark
        transparency = defaults.object(forKey: "theme.transparency") as? Double ?? theme.defaultTransparency
        density = Density(rawValue: defaults.string(forKey: "theme.density") ?? "") ?? .regular
        colorBlindStatus = defaults.object(forKey: "theme.colorBlind") as? Bool ?? false
        alertsEnabled = defaults.object(forKey: "alerts.enabled") as? Bool ?? true
        alertSettings = defaults.data(forKey: "alerts.settings").flatMap { try? JSONDecoder().decode(AlertSettings.self, from: $0) } ?? .default
        incidentsEnabled = defaults.object(forKey: "incidents.enabled") as? Bool ?? true
        incidentReports = defaults.object(forKey: "incidents.reports") as? Bool ?? true
        historyEnabled = defaults.object(forKey: "history.enabled") as? Bool ?? true
        menuBarMetrics = (defaults.stringArray(forKey: "menuBar.metrics") ?? []).compactMap(MenuBarMetric.init(rawValue:))
        if let saved = defaults.data(forKey: "menuBar.style").flatMap({ try? JSONDecoder().decode(MenuBarStyle.self, from: $0) }) {
            menuBarStyle = saved
        } else {
            // Before styles there was one switch, "Show MacPeek's icon too".
            var style = MenuBarStyle.default
            if defaults.object(forKey: "menuBar.showsIcon") as? Bool == false { style.icon = .hidden }
            menuBarStyle = style
        }
        groupAppHelpers = defaults.object(forKey: "groupAppHelpers") as? Bool ?? true
        updatePeekAdminInstalls = defaults.object(forKey: "updatePeek.adminInstalls") as? Bool ?? true
        cleanSchedule = defaults.data(forKey: "cleanPeek.schedule").flatMap { try? JSONDecoder().decode(CleanSchedule.self, from: $0) } ?? CleanSchedule()
        launchAtLogin = SMAppService.mainApp.status == .enabled
        applyTheme()
    }

    // MARK: Theme

    /// Aurora and Graphite are always dark; the others follow the Mode setting.
    var resolvedAppearance: AppearanceMode { theme.isDarkOnly ? .dark : appearance }

    /// The resolved appearance as it changes, for windows that set theirs directly.
    var resolvedAppearancePublisher: AnyPublisher<AppearanceMode, Never> {
        $appearance.combineLatest($theme).map { mode, theme in theme.isDarkOnly ? .dark : mode }
            .removeDuplicates().eraseToAnyPublisher()
    }

    var accent: ThemeAccent {
        if accentID == "custom" { return .custom(customAccent) }
        return theme.accents.first { $0.id == accentID } ?? theme.defaultAccent
    }

    var themeConfig: ThemeConfig {
        ThemeConfig(theme: theme, darkChoice: darkTheme, accent: accent, transparency: transparency, density: density,
                    colorBlindSafe: colorBlindStatus)
    }

    /// Puts back the default look: Liquid Glass, blue, automatic mode.
    func resetAppearance() {
        theme = .liquidGlass
        accentID = AppTheme.liquidGlass.defaultAccent.id
        appearance = .system
        darkTheme = .themeDark
        transparency = AppTheme.liquidGlass.defaultTransparency
        density = .regular
        colorBlindStatus = false
    }

    private func applyTheme() {
        let config = themeConfig
        if ThemeRuntime.shared.current != config {
            ThemeRuntime.shared.current = config
            themeIdentity &+= 1
        }
        let appearance = resolvedAppearance.nsAppearance
        if NSApp.appearance?.name != appearance?.name { NSApp.appearance = appearance }
    }

    /// Turns one reading on or off. New readings go at the end; the person can reorder them.
    func setMenuBarMetric(_ metric: MenuBarMetric, on: Bool) {
        if on {
            if !menuBarMetrics.contains(metric) { menuBarMetrics.append(metric) }
        } else {
            menuBarMetrics.removeAll { $0 == metric }
        }
    }

    /// Moves a shown reading one place left (-1) or right (+1).
    func moveMenuBarMetric(_ metric: MenuBarMetric, by offset: Int) {
        guard let index = menuBarMetrics.firstIndex(of: metric) else { return }
        let target = index + offset
        guard menuBarMetrics.indices.contains(target) else { return }
        menuBarMetrics.swapAt(index, target)
    }

    /// Never alert about this app again (from an alert's "Don't alert about this app").
    func ignoreInAlerts(_ processName: String) {
        guard !alertSettings.ignores(processName) else { return }
        alertSettings.ignoredProcesses.append(processName)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "Could not change login item (run the installed app from /Applications)."
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
#endif
