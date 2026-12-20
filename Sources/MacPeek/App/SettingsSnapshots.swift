#if os(macOS) && DEBUG
import AppKit
import SwiftUI
import VitalsKit
import SensorsKit

/// Debug builds only: `MacPeek --settings-snapshots <folder>` draws every Settings pane, in light and dark, and the
/// menu-bar styles, into PNG files, then quits. CI's UI snapshot job uses it to check the window's layout on macOS.
/// It uses its own UserDefaults suite, so it never touches the person's settings.
@MainActor
enum SettingsSnapshots {
    static func runIfRequested() -> Bool {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--settings-snapshots") else { return false }
        let folder = URL(fileURLWithPath: arguments.indices.contains(flag + 1) ? arguments[flag + 1] : "snapshots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        run(into: folder)
        return true
    }

    private static func run(into folder: URL) {
        let suiteName = "app.macpeek.snapshots"
        UserDefaults().removePersistentDomain(forName: suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings = AppSettings(defaults: defaults)
        let updater = UpdaterService()
        let monitor = VitalsMonitor(settings: settings, sensorReader: SystemSensorReader(), file: nil, defaults: defaults)
        let remote = RemoteManagementController(defaults: defaults)
        let registry = UtilityRegistry(modules: [], defaults: defaults)
        let router = UtilityRouter(registry: registry)
        let intro = RemoteIntroController(settings: settings, defaults: defaults)
        let controller = SettingsWindowController(settings: settings) { controller in
            AnyView(SettingsWindowView()
                .environmentObject(controller)
                .environmentObject(router)
                .environmentObject(registry)
                .environmentObject(settings)
                .environmentObject(updater)
                .environmentObject(remote)
                .environmentObject(intro)
                .environmentObject(monitor))
        }

        popover = {
            AnyView(MainPopoverView()
                .environmentObject(router)
                .environmentObject(registry)
                .environmentObject(settings)
                .environmentObject(updater)
                .environmentObject(remote)
                .environmentObject(intro)
                .environmentObject(monitor))
        }

        settings.menuBarMetrics = [.cpu, .memory, .network, .temperature]
        for mode in [AppearanceMode.light, .dark] {
            settings.appearance = mode
            for pane in SettingsPane.allCases {
                controller.pane = pane
                capture(controller.makeContentView(), size: SettingsWindowController.defaultSize, mode: mode,
                        to: folder.appendingPathComponent("\(mode.rawValue)-\(pane.rawValue).png"), titled: true)
                // The whole pane, however long, to check the parts below the fold.
                capture(controller.makeContentView(), size: NSSize(width: SettingsWindowController.defaultSize.width, height: 1700), mode: mode,
                        to: folder.appendingPathComponent("\(mode.rawValue)-\(pane.rawValue)-full.png"), titled: false)
            }
            // The smallest window the person can make.
            controller.pane = .menuBar
            capture(controller.makeContentView(), size: SettingsWindowController.minimumSize, mode: mode,
                    to: folder.appendingPathComponent("\(mode.rawValue)-menuBar-minimum.png"), titled: true)
            capture(AnyView(StyleGallery().environmentObject(settings)), size: NSSize(width: 760, height: 1100), mode: mode,
                    to: folder.appendingPathComponent("\(mode.rawValue)-styles.png"), titled: false)
            // Permissions as they look once given, and while the admin helper waits for approval.
            let granted = PermissionsModel(preview: (notifications: .ready, fullDiskAccess: .ready, adminHelper: .waiting))
            capture(AnyView(Form { PermissionsSection(model: granted) }.formStyle(.grouped).environmentObject(settings)),
                    size: NSSize(width: 600, height: 520), mode: mode,
                    to: folder.appendingPathComponent("\(mode.rawValue)-permissions-ready.png"), titled: false)
        }

        // Every theme, in each appearance it has: the Appearance pane and the popover's launcher.
        settings.menuBarMetrics = [.cpu, .memory, .network, .temperature]
        controller.pane = .appearance
        for theme in AppTheme.allCases {
            settings.theme = theme
            for mode in theme.isDarkOnly ? [AppearanceMode.dark] : [.light, .dark] {
                settings.appearance = mode
                capture(controller.makeContentView(), size: SettingsWindowController.defaultSize, mode: mode,
                        to: folder.appendingPathComponent("theme-\(theme.rawValue)-\(mode.rawValue).png"), titled: true)
                capture(popover(), size: NSSize(width: 380, height: 640), mode: mode,
                        to: folder.appendingPathComponent("popover-\(theme.rawValue)-\(mode.rawValue).png"), titled: false)
            }
        }
        // Liquid Glass at night in Aurora's colours, Graphite's mono accent, a custom accent, colour-blind status,
        // compact and roomy.
        settings.theme = .liquidGlass
        settings.appearance = .dark
        settings.darkTheme = .aurora
        capture(controller.makeContentView(), size: SettingsWindowController.defaultSize, mode: .dark,
                to: folder.appendingPathComponent("theme-glass-dark-aurora.png"), titled: true)
        settings.darkTheme = .themeDark
        settings.appearance = .light
        settings.customAccent = 0xD9480F
        settings.accentID = "custom"
        settings.colorBlindStatus = true
        settings.density = .compact
        capture(controller.makeContentView(), size: SettingsWindowController.defaultSize, mode: .light,
                to: folder.appendingPathComponent("theme-glass-light-custom-compact.png"), titled: true)
        settings.density = .roomy
        settings.transparency = 0
        capture(controller.makeContentView(), size: NSSize(width: SettingsWindowController.defaultSize.width, height: 1100), mode: .light,
                to: folder.appendingPathComponent("theme-glass-light-solid-roomy-full.png"), titled: false)
        settings.resetAppearance()
        // The appearance pane at the smallest window size.
        for mode in [AppearanceMode.light, .dark] {
            settings.appearance = mode
            capture(controller.makeContentView(), size: SettingsWindowController.minimumSize, mode: mode,
                    to: folder.appendingPathComponent("\(mode.rawValue)-appearance-minimum.png"), titled: true)
        }
        // Every menu-bar look, for each theme's accent.
        for theme in AppTheme.allCases {
            settings.theme = theme
            let mode: AppearanceMode = theme.isDarkOnly ? .dark : .light
            settings.appearance = mode
            capture(AnyView(StyleGallery(looksOnly: true).environmentObject(settings)), size: NSSize(width: 700, height: 700),
                    mode: mode, to: folder.appendingPathComponent("looks-\(theme.rawValue).png"), titled: false)
        }
        settings.resetAppearance()

        // Retina images for the README and the website.
        settings.menuBarMetrics = [.cpu, .memory, .gpu, .temperature]
        settings.appearance = .dark
        controller.pane = .menuBar
        capture(controller.makeContentView(), size: SettingsWindowController.defaultSize, mode: .dark,
                to: folder.appendingPathComponent("readme-settings-menubar-dark.png"), titled: true, scale: 2)
        settings.appearance = .light
        controller.pane = .appearance
        capture(controller.makeContentView(), size: SettingsWindowController.defaultSize, mode: .light,
                to: folder.appendingPathComponent("readme-settings-appearance-light.png"), titled: true, scale: 2)
        settings.theme = .aurora
        capture(controller.makeContentView(), size: SettingsWindowController.defaultSize, mode: .dark,
                to: folder.appendingPathComponent("readme-settings-appearance-aurora.png"), titled: true, scale: 2)
        settings.theme = .liquidGlass
        capture(AnyView(StyleGallery(looksOnly: true).environmentObject(settings)), size: NSSize(width: 700, height: 700),
                mode: .light, to: folder.appendingPathComponent("readme-menubar-looks.png"), titled: false, scale: 2)
        settings.resetAppearance()
        for mode in [AppearanceMode.light, .dark] {
            settings.appearance = mode
            capture(AnyView(StyleGallery(presetsOnly: true).environmentObject(settings)), size: NSSize(width: 620, height: 470),
                    mode: mode, to: folder.appendingPathComponent("readme-menubar-presets-\(mode.rawValue).png"), titled: false, scale: 2)
        }

        // Remote Management while on, for the sections shown only then.
        remote.setEnabled(true)
        spin(3)
        controller.pane = .remote
        for mode in [AppearanceMode.light, .dark] {
            settings.appearance = mode
            capture(controller.makeContentView(), size: NSSize(width: SettingsWindowController.defaultSize.width, height: 1700), mode: mode,
                    to: folder.appendingPathComponent("\(mode.rawValue)-remote-on-full.png"), titled: false)
        }
        remote.setEnabled(false)
        UserDefaults().removePersistentDomain(forName: suiteName)
        print("Settings snapshots written to \(folder.path)")
    }

    /// The popover's launcher, built the way the menu-bar controller builds it.
    private static var popover: () -> AnyView = { AnyView(EmptyView()) }

    static func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    static func capture(_ view: AnyView, size: NSSize, mode: AppearanceMode, to url: URL, titled: Bool,
                                scale: CGFloat = 1) {
        let style: NSWindow.StyleMask = titled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless]
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: size), styleMask: style,
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = mode.nsAppearance
        window.isReleasedWhenClosed = false
        // A colourful stand-in for the desktop, so the glass themes' transparency shows in the pictures.
        let desktop = ZStack {
            Color(hex: mode == .dark ? 0x2A2350 : 0xC9C3F0)
            RadialGradient(colors: [Color(hex: 0x7AA7FF), .clear], center: UnitPoint(x: 0.1, y: 0.1), startRadius: 0, endRadius: 700)
            RadialGradient(colors: [Color(hex: 0xFF9FC4), .clear], center: UnitPoint(x: 0.95, y: 0.9), startRadius: 0, endRadius: 650)
        }
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(desktop))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.setContentSize(size)
        window.orderFrontRegardless()
        spin(0.8)
        host.layoutSubtreeIfNeeded()
        let bounds = host.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * scale),
                                         pixelsHigh: Int(bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = bounds.size
        host.cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
        window.close()
    }
}

/// Every preset and a range of single changes, each on a light and a dark menu bar.
private struct StyleGallery: View {
    @EnvironmentObject private var settings: AppSettings
    var presetsOnly = false
    var looksOnly = false

    private var variants: [(String, MenuBarStyle)] {
        if looksOnly {
            return MenuBarStyle.Look.allCases.map { look in
                var style = MenuBarStyle.default
                style.look = look
                return ("\(look.title) · \(settings.theme.title), \(settings.accent.name)", style)
            }
        }
        var list: [(String, MenuBarStyle)] = MenuBarPreset.allCases.map { (presetsOnly ? $0.title : "Preset: \($0.title)", $0.style) }
        if presetsOnly { return list }
        var s = MenuBarStyle.default
        s.meter = .bar; list.append(("Bar meters", s))
        s = .default; s.meter = .ring; s.colorMode = .accent; s.tint = .purple; list.append(("Rings, purple", s))
        s = .default; s.textSize = .small; s.typeface = .monospaced; list.append(("Small mono", s))
        s = .default; s.textSize = .large; s.typeface = .rounded; s.weight = .bold; list.append(("Large rounded bold", s))
        s = .default; s.separator = .dot; s.spacing = .wide; list.append(("Dots, wide", s))
        s = .default; s.layout = .stacked; s.meter = .bar; s.colorMode = .load; list.append(("Stacked, bars, by load", s))
        s = .default; s.icon = .gauge; s.colorMode = .monochrome; list.append(("Gauge icon, mono", s))
        s = .default; s.icon = .chip; s.layout = .valuesOnly; s.colorMode = .accent; s.tint = .teal; list.append(("Chip, values, teal", s))
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(variants.enumerated()), id: \.offset) { _, variant in
                VStack(alignment: .leading, spacing: 2) {
                    Text(variant.0).font(.system(size: 11, weight: .semibold)).foregroundStyle(PeekTheme.muted)
                    MenuBarPreview(metrics: presetsOnly ? [.cpu, .memory, .gpu, .temperature] : [.cpu, .memory, .network, .gpu, .temperature],
                                   style: variant.1,
                                   sample: MenuBarSettingsPane.sample, trend: MenuBarSettingsPane.sampleTrend)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(PeekTheme.ground)
        .preferredColorScheme(settings.resolvedAppearance.colorScheme)
    }
}
#endif
