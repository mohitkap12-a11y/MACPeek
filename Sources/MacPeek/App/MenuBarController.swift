#if os(macOS)
import AppKit
import SwiftUI
import Combine
import MacPeekCore
import PortPeekKit
import VitalsKit
import LookKit

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let router: UtilityRouter
    private let registry: UtilityRegistry
    private let settings: AppSettings
    private let monitor: VitalsMonitor
    private var observers: Set<AnyCancellable> = []
    private let remote: RemoteManagementController
    /// The launcher in a window: used when macOS hides the menu-bar icon (a full menu bar, or the notch), so MacPeek
    /// can still be opened by launching it again.
    private var window: NSWindow?
    private let makeContent: () -> AnyView

    init(router: UtilityRouter, registry: UtilityRegistry, settings: AppSettings, updater: UpdaterService,
         remote: RemoteManagementController, remoteIntro: RemoteIntroController, monitor: VitalsMonitor,
         peeks: PeekController, home: HomeModel) {
        self.router = router
        self.registry = registry
        self.settings = settings
        self.remote = remote
        self.monitor = monitor
        makeContent = {
            AnyView(MainPopoverView()
                .environmentObject(router)
                .environmentObject(registry)
                .environmentObject(settings)
                .environmentObject(updater)
                .environmentObject(remote)
                .environmentObject(remoteIntro)
                .environmentObject(monitor)
                .environmentObject(peeks)
                .environmentObject(home))
        }
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = NSSize(width: 380, height: 640)
        popover.contentViewController = NSHostingController(rootView: makeContent())

        // The popover window does not reliably follow NSApp.appearance, so apply the chosen theme to it directly.
        popover.appearance = settings.appearance.nsAppearance
        settings.$look.sink { [weak self] look in
            let mode = AppearanceResolution(look: look)
            self?.popover.appearance = mode.nsAppearance
            self?.window?.appearance = mode.nsAppearance
        }
        .store(in: &observers)

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        // While Remote management is on, the icon carries a dot and the tooltip says so: it is never on unseen. Open
        // tunnels are said too, and listed in the right-click menu with Close. The readout follows the monitor.
        remote.$isEnabled.sink { [weak self] _ in Task { @MainActor in self?.updateButton() } }.store(in: &observers)
        remote.$snapshot.sink { [weak self] _ in Task { @MainActor in self?.updateButton() } }.store(in: &observers)
        monitor.$latest.sink { [weak self] _ in Task { @MainActor in self?.updateButton() } }.store(in: &observers)
        settings.objectWillChange.sink { [weak self] _ in Task { @MainActor in self?.updateButton() } }.store(in: &observers)
        updateButton()
    }

    // MARK: - The button

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let enabled = remote.isEnabled
        let tunnels = enabled ? remote.snapshot?.tunnels.count ?? 0 : 0
        let icon = MenuBarController.makeIcon(remote: enabled)
        let metrics = settings.menuBarMetrics
        let tunnelText = tunnels == 0 ? "" : tunnels == 1 ? ", 1 tunnel open" : ", \(tunnels) tunnels open"
        var description = enabled ? "MacPeek, Remote management on\(tunnelText)" : "MacPeek"
        if metrics.isEmpty {
            statusItem.length = NSStatusItem.squareLength
            button.attributedTitle = NSAttributedString(string: "")
            button.image = icon
            button.imagePosition = .imageOnly
        } else {
            let items = MenuBarReadout.items(for: metrics, sample: monitor.latest)
            // Fixed width, sized for the widest possible readout, so the item (and the popover under it) never moves.
            let showsIcon = settings.menuBarShowsIcon
            let remoteDot = enabled && !showsIcon
            let widest = Self.readoutTitle(MenuBarReadout.widestItems(for: metrics), remoteDot: remoteDot, look: settings.look).size().width
            statusItem.length = ceil(widest) + (showsIcon ? icon.size.width + 6 : 0) + 14
            let look = settings.look
            if look.menuBarLook == .capsule {
                // One image: the icon (when shown) then the capsule, so the item keeps its fixed width.
                let capsule = Self.capsuleImage(Self.readoutTitle(items, remoteDot: remoteDot, look: look), look: look)
                button.attributedTitle = NSAttributedString(string: "")
                button.image = showsIcon ? Self.combine(icon, capsule) : capsule
                button.imagePosition = .imageOnly
                statusItem.length = (button.image?.size.width ?? 40) + 8
            } else {
                button.attributedTitle = Self.readoutTitle(items, remoteDot: remoteDot, look: look)
                if showsIcon {
                    button.image = icon
                    button.imagePosition = .imageLeading
                } else {
                    button.image = nil
                    button.imagePosition = .noImage
                }
            }
            description += ". " + MenuBarReadout.spokenText(items)
        }
        button.setAccessibilityLabel(description)
        button.toolTip = enabled ? "MacPeek — Remote management is on\(tunnelText)" : "MacPeek"
    }

    /// "CPU 42%  MEM 61%  ↓1.2M ↑30K  58°" in the chosen menu-bar look: labels small, values in a monospaced-digit font,
    /// warning and critical values in the status colours.
    static func readoutTitle(_ items: [ReadoutItem], remoteDot: Bool = false,
                             look: LookSettings = ThemeRuntime.shared.look) -> NSAttributedString {
        let style = look.menuBarLook
        let title = NSMutableAttributedString()
        let accent = menuBarAccent(look)
        let mono = style == .terminal
        let valueFont = mono ? NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium)
                             : NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let labelFont = mono ? NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
                             : NSFont.systemFont(ofSize: 9, weight: .semibold)
        let status = look.statusPalette
        func levelColor(_ level: ReadoutLevel) -> NSColor? {
            switch level {
            case .warning: return status.warn.nsColor
            case .critical: return status.bad.nsColor
            case .normal: return nil
            }
        }
        if remoteDot { title.append(NSAttributedString(string: "● ", attributes: [.font: labelFont])) }
        for (index, item) in items.enumerated() {
            if index > 0 {
                let separator: String
                switch style {
                case .quiet, .traffic, .capsule: separator = "  "
                case .terminal: separator = " "
                default: separator = " │ "
                }
                title.append(NSAttributedString(string: separator, attributes: [.font: valueFont, .foregroundColor: NSColor.tertiaryLabelColor]))
            }
            if style == .traffic {
                title.append(NSAttributedString(string: "● ", attributes: [
                    .font: NSFont.systemFont(ofSize: 8), .baselineOffset: 1.5,
                    .foregroundColor: levelColor(item.level) ?? status.good.nsColor]))
            }
            if let label = item.label, style != .quiet {
                let text = mono ? label.lowercased() + ":" : label + " "
                var attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .baselineOffset: mono ? 0 : 1]
                if mono || style == .accent { attributes[.foregroundColor] = accent }
                if style == .capsule { attributes[.foregroundColor] = NSColor.white.withAlphaComponent(0.8) }
                title.append(NSAttributedString(string: text, attributes: attributes))
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: valueFont]
            switch style {
            case .accent: attributes[.foregroundColor] = levelColor(item.level) ?? accent
            case .quiet: attributes[.foregroundColor] = levelColor(item.level) ?? NSColor.secondaryLabelColor
            case .capsule: attributes[.foregroundColor] = NSColor.white
            case .glow:
                let shadow = NSShadow()
                shadow.shadowColor = (levelColor(item.level) ?? accent).withAlphaComponent(0.9)
                shadow.shadowBlurRadius = 4
                shadow.shadowOffset = .zero
                attributes[.shadow] = shadow
                attributes[.foregroundColor] = levelColor(item.level) ?? accent
            default:
                if let color = levelColor(item.level) { attributes[.foregroundColor] = color }
            }
            title.append(NSAttributedString(string: item.value, attributes: attributes))
        }
        return title
    }

    /// The accent the menu bar uses: the theme's when the look follows it, macOS's otherwise.
    static func menuBarAccent(_ look: LookSettings) -> NSColor {
        look.menuBarFollowsAccent ? look.accent.color.nsColor : NSColor.controlAccentColor
    }

    /// The Capsule look: the readout on an accent capsule, drawn as an image (a title can't have a background).
    static func capsuleImage(_ title: NSAttributedString, look: LookSettings) -> NSImage {
        let size = title.size()
        let imageSize = NSSize(width: ceil(size.width) + 14, height: 18)
        let image = NSImage(size: imageSize, flipped: false) { rect in
            menuBarAccent(look).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 8.5, yRadius: 8.5).fill()
            title.draw(at: NSPoint(x: 7, y: (rect.height - size.height) / 2))
            return true
        }
        image.isTemplate = false
        return image
    }

    /// A sample readout in a look, for Settings → Menu bar.
    static func preview(look style: MenuBarLook, settings look: LookSettings) -> NSImage {
        var look = look
        look.menuBarLook = style
        let items = [ReadoutItem(metric: .cpu, label: "CPU", value: "42%"),
                     ReadoutItem(metric: .memory, label: "MEM", value: "78%", level: .warning),
                     ReadoutItem(metric: .gpu, label: "GPU", value: "96%", level: .critical)]
        let title = readoutTitle(items, look: look)
        if style == .capsule { return capsuleImage(title, look: look) }
        let size = title.size()
        return NSImage(size: NSSize(width: ceil(size.width) + 4, height: 18), flipped: false) { rect in
            title.draw(at: NSPoint(x: 2, y: (rect.height - size.height) / 2))
            return true
        }
    }

    /// False when macOS hides the menu-bar item: the menu bar is full, or the item would sit under the notch.
    var isIconVisible: Bool {
        guard statusItem.isVisible, let window = statusItem.button?.window else { return false }
        guard window.occlusionState.contains(.visible) else { return false }
        return NSScreen.screens.contains { $0.frame.intersects(window.frame) }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        window?.close()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Opens MacPeek on a screen: under the menu-bar icon when it can be seen, otherwise in a window.
    func show(_ route: Route = .launcher) {
        if isIconVisible {
            if !popover.isShown { showPopover() }
        } else {
            showWindow()
        }
        router.go(route)
    }

    func closePopover() {
        if popover.isShown { popover.performClose(nil) }
    }

    /// Opens or closes MacPeek (the global shortcut).
    func toggle() {
        if popover.isShown || window?.isVisible == true {
            closePopover()
            window?.close()
        } else {
            show(.launcher)
        }
    }

    /// MacPeek was launched again while running (from Finder, Spotlight or the Dock).
    func reopen() { show(.launcher) }

    private func showWindow() {
        if popover.isShown { popover.performClose(nil) }
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 640), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "MacPeek"
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: makeContent())
        window.appearance = settings.appearance.nsAppearance
        window.delegate = self
        window.center()
        self.window = window
        router.popoverWillShow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        router.popoverDidClose()
        window = nil
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let tunnels = remote.isEnabled ? remote.snapshot?.tunnels ?? [] : []
        if !tunnels.isEmpty {
            menu.addItem(withTitle: tunnels.count == 1 ? "1 tunnel open" : "\(tunnels.count) tunnels open", action: nil, keyEquivalent: "")
            for tunnel in tunnels {
                let item = menu.addItem(withTitle: "Close port \(tunnel.port) (\(tunnel.consoleName))", action: #selector(closeTunnel(_:)),
                                        keyEquivalent: "")
                item.target = self
                item.representedObject = tunnel.id
            }
            menu.addItem(.separator())
        }
        if !monitor.recentAlerts.isEmpty {
            menu.addItem(withTitle: "Recent Alerts…", action: #selector(openAlerts), keyEquivalent: "").target = self
        }
        if settings.historyEnabled {
            menu.addItem(withTitle: "History…", action: #selector(openHistory), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Refresh", action: #selector(refreshNow), keyEquivalent: "r").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MacPeek", action: #selector(quit), keyEquivalent: "q").target = self
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openAlerts() { show(.alerts) }
    @objc private func openHistory() { show(.history) }
    @objc private func refreshNow() { registry.refreshSummaries() }
    @objc private func closeTunnel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        remote.closeTunnel(id)
    }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: NSPopoverDelegate — utilities refresh only while their screen is visible.

    func popoverWillShow(_ notification: Notification) { router.popoverWillShow() }
    func popoverDidClose(_ notification: Notification) { router.popoverDidClose() }

    /// The icon beside a capsule, in the menu bar's text colour (a combined image can't be a template).
    static func combine(_ icon: NSImage, _ capsule: NSImage) -> NSImage {
        let size = NSSize(width: icon.size.width + 4 + capsule.size.width, height: max(icon.size.height, capsule.size.height))
        return NSImage(size: size, flipped: false) { rect in
            let tinted = NSImage(size: icon.size, flipped: false) { iconRect in
                icon.draw(in: iconRect)
                NSColor.labelColor.set()
                iconRect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: NSRect(x: 0, y: (rect.height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height))
            capsule.draw(in: NSRect(x: icon.size.width + 4, y: (rect.height - capsule.size.height) / 2,
                                    width: capsule.size.width, height: capsule.size.height))
            return true
        }
    }

    /// Monochrome template icon: a magnifier ("peek") whose lens holds a dot.
    /// Template images adapt automatically to light/dark menu bars and Retina. With `remote`, a dot at the top right
    /// shows that Remote management is on.
    static func makeIcon(remote: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let lens = NSBezierPath(ovalIn: NSRect(x: 2.5, y: 6.5, width: 9, height: 9))
            lens.lineWidth = 1.6
            lens.stroke()
            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 10.2, y: 7.8))
            handle.line(to: NSPoint(x: 15, y: 3))
            handle.lineWidth = 2
            handle.lineCapStyle = .round
            handle.stroke()
            NSBezierPath(ovalIn: NSRect(x: 5.4, y: 9.4, width: 3.2, height: 3.2)).fill()
            if remote { NSBezierPath(ovalIn: NSRect(x: 13, y: 12.5, width: 4.5, height: 4.5)).fill() }
            return true
        }
        image.isTemplate = true
        return image
    }
}
#endif
