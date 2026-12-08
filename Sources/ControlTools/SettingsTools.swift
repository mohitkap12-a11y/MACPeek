import Foundation
import PeekKit
import ControlKit
import LookKit

/// MacPeek settings agents may read and change (besides the look).
public enum GeneralSetting: String, CaseIterable, Sendable {
    case refreshInterval, confirmBeforeKill, notifications, alertsEnabled, historyEnabled, launchAtLogin, menuBarShowsIcon, groupAppHelpers

    public var summary: String {
        switch self {
        case .refreshInterval: return "Seconds between refreshes of open screens and Home widgets (1–10)."
        case .confirmBeforeKill: return "Ask before quitting a process or freeing a port from MacPeek's own UI."
        case .notifications: return "Show macOS notifications for alerts."
        case .alertsEnabled: return "Watch for high CPU, memory pressure, full disks and heat in the background."
        case .historyEnabled: return "Keep the 24-hour history."
        case .launchAtLogin: return "Open MacPeek when you log in."
        case .menuBarShowsIcon: return "Show MacPeek's icon next to the menu-bar readout."
        case .groupAppHelpers: return "Group an app's helper processes under the app."
        }
    }

    public var isNumber: Bool { self == .refreshInterval }
}

/// Where settings live (the app's UserDefaults); tests pass a dictionary.
public protocol SettingsBackend: Sendable {
    func look() -> LookSettings
    func setLook(_ look: LookSettings) throws
    func value(_ setting: GeneralSetting) -> JSONValue
    func set(_ setting: GeneralSetting, to value: JSONValue) throws
}

public struct SettingsToolProvider: ToolProvider {
    let backend: SettingsBackend
    public init(backend: SettingsBackend) { self.backend = backend }

    private static func enumSchema<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ description: String) -> JSONValue where T.RawValue == String {
        ["type": "string", "enum": .array(T.allCases.map { .string($0.rawValue) }), "description": .string(description)]
    }

    public func tools() async -> [ControlTool] {
        [
            ControlTool(name: "settings_get", description: "MacPeek's current look (theme, accent, mode, menu-bar look…) and settings, with the allowed values.",
                        group: .read, peek: BuiltinPeeks.systemID),
            ControlTool(name: "themes_list", description: "MacPeek's themes with their accent colours and menu-bar looks.", group: .read, peek: BuiltinPeeks.systemID),
            ControlTool(name: "look_set", title: "Change MacPeek's look",
                        description: "Change MacPeek's look. Pass only what should change. Accent ids depend on the theme (see themes_list).",
                        inputSchema: ["type": "object", "properties": [
                            "theme": Self.enumSchema(ThemeID.self, "glass (default), bento, aurora or graphite."),
                            "accent": ["type": "string", "description": "Accent id for the theme, e.g. blue, peach, lagoon, amber."],
                            "mode": Self.enumSchema(AppearanceMode.self, "Follow the system, or force light or dark."),
                            "darkTheme": Self.enumSchema(DarkThemeChoice.self, "What Dark mode shows for Glass and Bento."),
                            "transparency": ["type": "number", "minimum": 0, "maximum": 1, "description": "0 solid … 1 most see-through."],
                            "density": Self.enumSchema(Density.self, "Spacing."),
                            "menuBarLook": Self.enumSchema(MenuBarLook.self, "How the menu-bar readout is drawn."),
                            "menuBarFollowsAccent": ["type": "boolean", "description": "Colour the menu bar with the app accent."],
                            "statusColors": Self.enumSchema(StatusPalette.self, "standard or colorBlindSafe."),
                        ]],
                        group: .settings, peek: BuiltinPeeks.systemID),
            ControlTool(name: "settings_set", title: "Change a MacPeek setting", description: "Change one MacPeek setting.",
                        inputSchema: ["type": "object", "properties": [
                            "key": Self.enumSchema(GeneralSetting.self, "The setting."),
                            "value": ["description": "true/false, or a number for refreshInterval."],
                        ], "required": ["key", "value"]],
                        group: .settings, peek: BuiltinPeeks.systemID),
        ]
    }

    public func call(_ name: String, arguments: JSONValue) async throws -> ToolOutput {
        switch name {
        case "settings_get":
            return ToolOutput(text: "Theme \(backend.look().theme.title), accent \(backend.look().accent.name).", data: snapshot())
        case "themes_list":
            let themes: [JSONValue] = ThemeID.allCases.map { theme in
                ["id": .string(theme.rawValue), "title": .string(theme.title), "summary": .string(theme.summary), "dark": .bool(theme.isDark),
                 "accents": .array(theme.accents.map { ["id": .string($0.id), "name": .string($0.name), "color": .string($0.color.hex)] })]
            }
            return ToolOutput(text: "\(themes.count) themes.", data: ["themes": .array(themes),
                                                                      "menuBarLooks": .array(MenuBarLook.allCases.map { .string($0.rawValue) })])
        case "look_set":
            var look = backend.look()
            var changes: [String] = []
            func decode<T: RawRepresentable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
                guard let raw = arguments[key]?.stringValue else { return nil }
                guard let value = T(rawValue: raw) else { throw ToolError("\(raw) is not a valid \(key).") }
                changes.append("\(key) \(raw)")
                return value
            }
            if let theme = try decode("theme", ThemeID.self) { look.theme = theme }
            if let accent = arguments["accent"]?.stringValue {
                do { try look.setAccent(accent) } catch { throw ToolError((error as? LookError)?.message ?? "\(error)") }
                changes.append("accent \(accent)")
            }
            if let mode = try decode("mode", AppearanceMode.self) { look.mode = mode }
            if let dark = try decode("darkTheme", DarkThemeChoice.self) { look.darkTheme = dark }
            if let density = try decode("density", Density.self) { look.density = density }
            if let menuBar = try decode("menuBarLook", MenuBarLook.self) { look.menuBarLook = menuBar }
            if let status = try decode("statusColors", StatusPalette.self) { look.statusPalette = status }
            if let transparency = arguments["transparency"]?.doubleValue {
                look.transparency = min(max(transparency, 0), 1)
                changes.append("transparency \(look.transparency)")
            }
            if let follows = arguments["menuBarFollowsAccent"]?.boolValue {
                look.menuBarFollowsAccent = follows
                changes.append("menuBarFollowsAccent \(follows)")
            }
            guard !changes.isEmpty else { throw ToolError("Nothing to change. Pass theme, accent, mode, density, menuBarLook…") }
            try backend.setLook(look)
            return ToolOutput(text: "Changed " + changes.joined(separator: ", ") + ".", data: snapshot())
        case "settings_set":
            guard let key = arguments["key"]?.stringValue else { throw ToolError.missing("key") }
            guard let setting = GeneralSetting(rawValue: key) else {
                throw ToolError("Unknown setting \(key). Known: \(GeneralSetting.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            guard let value = arguments["value"] else { throw ToolError.missing("value") }
            if setting.isNumber {
                guard let number = value.doubleValue, (1...10).contains(number) else { throw ToolError("\(key) must be a number from 1 to 10.") }
                try backend.set(setting, to: .number(number))
            } else {
                guard let flag = value.boolValue else { throw ToolError("\(key) must be true or false.") }
                try backend.set(setting, to: .bool(flag))
            }
            return ToolOutput(text: "Set \(key) to \(backend.value(setting).jsonText).", data: snapshot())
        default:
            throw ToolError("Unknown tool \(name).")
        }
    }

    func snapshot() -> JSONValue {
        let look = backend.look()
        var general: [String: JSONValue] = [:]
        for setting in GeneralSetting.allCases { general[setting.rawValue] = backend.value(setting) }
        return [
            "look": [
                "theme": .string(look.theme.rawValue), "accent": .string(look.accent.id), "mode": .string(look.mode.rawValue),
                "darkTheme": .string(look.darkTheme.rawValue), "transparency": .number(look.transparency),
                "density": .string(look.density.rawValue), "menuBarLook": .string(look.menuBarLook.rawValue),
                "menuBarFollowsAccent": .bool(look.menuBarFollowsAccent), "statusColors": .string(look.statusPalette.rawValue),
            ],
            "settings": .object(general),
        ]
    }
}
