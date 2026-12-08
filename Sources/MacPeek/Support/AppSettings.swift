#if os(macOS)
import AppKit
import SwiftUI
import ServiceManagement
import VitalsKit
import LookKit

/// Light, dark or the system's, as the look asks for it (Aurora and Graphite are always dark).
struct AppearanceResolution: Equatable {
    let look: LookSettings

    private var forced: Bool? {
        if look.theme.isDark { return true }
        switch look.mode {
        case .auto: return nil
        case .light: return false
        case .dark: return true
        }
    }

    var colorScheme: ColorScheme? { forced.map { $0 ? .dark : .light } }
    var nsAppearance: NSAppearance? { forced.flatMap { NSAppearance(named: $0 ? .darkAqua : .aqua) } }
}

/// MacPeek's settings, persisted in UserDefaults. Nothing is ever transmitted.
@MainActor
final class AppSettings: ObservableObject {
    static let refreshChoices: [Double] = [1, 2, 5, 10]

    @Published var refreshInterval: Double { didSet { defaults.set(refreshInterval, forKey: "refreshInterval") } }
    @Published var confirmBeforeKill: Bool { didSet { defaults.set(confirmBeforeKill, forKey: "confirmBeforeKill") } }
    @Published var showNotifications: Bool { didSet { defaults.set(showNotifications, forKey: "showNotifications") } }
    /// Theme, accent, light/dark, transparency, density, menu-bar look and status colours.
    @Published var look: LookSettings {
        didSet {
            guard look != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(look), forKey: "look")
            ThemeRuntime.shared.look = look
            NSApp.appearance = appearance.nsAppearance
            lookVersion += 1
        }
    }
    /// Changes with every look change; the popover and windows redraw from scratch when it does.
    @Published private(set) var lookVersion = 0
    var appearance: AppearanceResolution { AppearanceResolution(look: look) }
    /// Global shortcut that opens MacPeek (⌥⌘M by default); off when empty.
    @Published var openShortcut: String { didSet { defaults.set(openShortcut, forKey: "shortcut.open") } }
    /// Alerts (runaway processes, memory growth, pressure, swap, network, heat). On by default; each one can be turned off.
    @Published var alertsEnabled: Bool { didSet { defaults.set(alertsEnabled, forKey: "alerts.enabled") } }
    @Published var alertSettings: AlertSettings {
        didSet { defaults.set(try? JSONEncoder().encode(alertSettings), forKey: "alerts.settings") }
    }
    /// The 24-hour history of CPU, memory, network, GPU and temperature, kept on this Mac.
    @Published var historyEnabled: Bool { didSet { defaults.set(historyEnabled, forKey: "history.enabled") } }
    /// What the menu-bar readout shows next to the icon. Empty (the default) shows the icon only.
    @Published var menuBarMetrics: [MenuBarMetric] {
        didSet { defaults.set(menuBarMetrics.map(\.rawValue), forKey: "menuBar.metrics") }
    }
    /// With a readout, whether MacPeek's magnifier icon stays in front of it.
    @Published var menuBarShowsIcon: Bool { didSet { defaults.set(menuBarShowsIcon, forKey: "menuBar.showsIcon") } }
    /// Process lists group an app's helper processes (browser tabs, Electron helpers) under the app.
    @Published var groupAppHelpers: Bool { didSet { defaults.set(groupAppHelpers, forKey: "groupAppHelpers") } }
    @Published private(set) var launchAtLogin: Bool
    @Published var launchAtLoginError: String?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let interval = defaults.double(forKey: "refreshInterval")
        refreshInterval = interval > 0 ? interval : 2
        confirmBeforeKill = defaults.object(forKey: "confirmBeforeKill") as? Bool ?? true
        showNotifications = defaults.object(forKey: "showNotifications") as? Bool ?? true
        if let data = defaults.data(forKey: "look"), let saved = try? JSONDecoder().decode(LookSettings.self, from: data) {
            look = saved
        } else {
            // Before 1.0 there was only System / Light / Dark.
            var migrated = LookSettings()
            switch defaults.string(forKey: "appearance") {
            case "light": migrated.mode = .light
            case "dark": migrated.mode = .dark
            default: migrated.mode = .auto
            }
            look = migrated
        }
        openShortcut = defaults.string(forKey: "shortcut.open") ?? "⌥⌘M"
        alertsEnabled = defaults.object(forKey: "alerts.enabled") as? Bool ?? true
        alertSettings = defaults.data(forKey: "alerts.settings").flatMap { try? JSONDecoder().decode(AlertSettings.self, from: $0) } ?? .default
        historyEnabled = defaults.object(forKey: "history.enabled") as? Bool ?? true
        menuBarMetrics = (defaults.stringArray(forKey: "menuBar.metrics") ?? []).compactMap(MenuBarMetric.init(rawValue:))
        menuBarShowsIcon = defaults.object(forKey: "menuBar.showsIcon") as? Bool ?? true
        groupAppHelpers = defaults.object(forKey: "groupAppHelpers") as? Bool ?? true
        launchAtLogin = SMAppService.mainApp.status == .enabled
        ThemeRuntime.shared.look = look
        NSApp.appearance = appearance.nsAppearance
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
