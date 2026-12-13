#if os(macOS)
import AppKit
import Combine
import Sparkle

/// In-app updates through Sparkle. The update feed is a GitHub release asset (`SUFeedURL` in Info.plist) and every
/// update archive is verified against the EdDSA public key in `SUPublicEDKey`, so a tampered download is rejected.
///
/// Sparkle only runs from a packaged release build that carries a real public key. `swift run` builds and local
/// ad-hoc builds have none, so the updater stays off there and the UI says so instead of failing.
///
/// Preview builds: a Mac with the hidden `receivePreviewBuilds` default reads the preview feed (`MacPeekPreviewFeedURL`
/// in Info.plist, `appcast-beta.xml`) instead of `SUFeedURL`, so `v*-beta.N` tags reach only opted-in Macs
/// (docs/release.md, "Preview builds").
///
///     defaults write app.macpeek.MacPeek receivePreviewBuilds -bool YES     # opt in
///     defaults delete app.macpeek.MacPeek receivePreviewBuilds              # back to stable
@MainActor
final class UpdaterService: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    /// The hidden opt-in for preview (beta) builds. Not shown in the UI until it is set.
    nonisolated static let previewBuildsKey = "receivePreviewBuilds"

    /// True when this Mac reads the preview feed. Settings shows it only while true, with a way back to stable.
    @Published private(set) var receivesPreviewBuilds = UserDefaults.standard.bool(forKey: UpdaterService.previewBuildsKey)

    /// True when this build can check for updates (packaged app with a real `SUPublicEDKey`).
    let isAvailable: Bool
    @Published private(set) var canCheckForUpdates = false
    /// Mirrors Sparkle's "check automatically" setting (about once a day). Sparkle persists it in UserDefaults.
    @Published var automaticallyChecks: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }

    private var controller: SPUStandardUpdaterController?
    private var cancellable: AnyCancellable?

    /// An update Sparkle downloaded and set to install when the app quits, and the block that installs it now.
    /// The app runs for weeks without quitting, so a waiting update goes stale: Sparkle installs it before looking at
    /// newer versions, which is how a Mac on 0.5.0 went to 0.6.0 first although 2.0.0 was out. So it is installed soon:
    /// when the person checks for updates, or once the Mac has been idle for a while.
    @Published private(set) var pendingVersion: String?
    private var installPending: (() -> Void)?
    private var idleTimer: Timer?
    /// Set just before a waiting update installs: the relaunched app checks again at once, so a newer release follows
    /// without waiting a day.
    nonisolated static let checkAfterInstallKey = "updates.checkAfterInstall"
    /// No keyboard or mouse input for this long counts as idle.
    nonisolated static let idleSeconds: TimeInterval = 15 * 60
    /// Whether restarting now would cut nothing off (no tunnel open through Remote Management). Set by the app.
    var mayRestart: @MainActor () -> Bool = { true }

    override init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        isAvailable = Bundle.main.bundleURL.pathExtension == "app" && !key.isEmpty && !key.hasPrefix("__")
        automaticallyChecks = false
        super.init()
        guard isAvailable else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        cancellable = controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.canCheckForUpdates = value }
        if UserDefaults.standard.bool(forKey: Self.checkAfterInstallKey) {
            UserDefaults.standard.removeObject(forKey: Self.checkAfterInstallKey)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak controller] in controller?.updater.checkForUpdatesInBackground() }
        }
    }

    /// With an update already waiting, Sparkle would only offer that one, so offer to install it now; the relaunched
    /// app then checks for anything newer by itself.
    func checkForUpdates() {
        guard let pendingVersion, installPending != nil else {
            controller?.checkForUpdates(nil)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "MacPeek \(pendingVersion) is ready to install"
        alert.informativeText = "MacPeek restarts to finish the update, then checks for anything newer."
        alert.addButton(withTitle: "Restart Now")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { installNow() }
    }

    private func installNow() {
        guard let install = installPending else { return }
        installPending = nil
        pendingVersion = nil
        idleTimer?.invalidate()
        idleTimer = nil
        UserDefaults.standard.set(true, forKey: Self.checkAfterInstallKey)
        install()
    }

    /// Installs the waiting update once nobody has used the Mac for `idleSeconds` and no tunnel is open.
    private func waitForIdle() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.installPending != nil else { return }
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
                guard idle >= Self.idleSeconds, self.mayRestart() else { return }
                self.installNow()
            }
        }
    }

    /// Leave the preview feed. Sparkle never downgrades, so the preview stays installed until a newer stable release.
    func stopPreviewBuilds() {
        UserDefaults.standard.removeObject(forKey: Self.previewBuildsKey)
        receivesPreviewBuilds = false
    }

    // MARK: SPUUpdaterDelegate

    /// Sparkle downloaded an update to install on quit. Keep the block that installs it now (`checkForUpdates`,
    /// `waitForIdle`). Returning true only means MacPeek reminds the person; quitting still installs it as before.
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        let version = item.displayVersionString
        Task { @MainActor in
            self.pendingVersion = version
            self.installPending = immediateInstallHandler
            self.waitForIdle()
        }
        return true
    }

    /// nil keeps `SUFeedURL` (stable). With the opt-in set, the preview feed from `MacPeekPreviewFeedURL`.
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        guard UserDefaults.standard.bool(forKey: Self.previewBuildsKey),
              let preview = Bundle.main.object(forInfoDictionaryKey: "MacPeekPreviewFeedURL") as? String,
              preview.hasPrefix("https://") else { return nil }
        return preview
    }

    // MARK: SPUStandardUserDriverDelegate
    // MacPeek has no Dock icon or main window, so bring Sparkle's alert to the front when it shows an update.

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard handleShowingUpdate else { return }
        Task { @MainActor in NSApp.activate(ignoringOtherApps: true) }
    }
}
#endif
