#if os(macOS)
import Foundation
import ServiceManagement
import AgentServiceKit
import BatchKit

/// MacPeek's admin-installs helper (docs/admin-installs.md): `macpeek-admin-helper`, bundled in Contents/MacOS and
/// registered with launchd through SMAppService only while Settings ▸ Remote Management ▸ Allow admin installs is on.
/// macOS then asks an administrator to approve it in System Settings ▸ General ▸ Login Items before it ever runs.
/// Turning the switch off unregisters it: it stops and does not start again at boot.
enum AdminInstallsHelper {
    static let plistName = "app.macpeek.MacPeek.admin.plist"
    static let socket = "/var/run/app.macpeek.MacPeek.admin.sock"
    static let defaultsKey = "remote.allowAdminInstalls"

    enum Status: Equatable {
        /// Off: not registered (the default).
        case off
        /// Registered; waiting for an administrator in System Settings ▸ General ▸ Login Items.
        case needsApproval
        /// Approved and running.
        case on
        /// This copy of MacPeek has no helper (a build without it, or MacPeek is not in Applications).
        case unavailable(String)
    }

    private static var service: SMAppService { SMAppService.daemon(plistName: plistName) }

    static var status: Status {
        switch service.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        case .notRegistered: return .off
        case .notFound: return .unavailable("This copy of MacPeek has no admin helper. Move MacPeek to Applications and try again.")
        @unknown default: return .off
        }
    }

    /// Registers the helper; macOS asks an administrator to approve it. Throws only when macOS really refused.
    ///
    /// For a daemon that still needs approval, `register()` throws "Operation not permitted" (EPERM) even though it did
    /// register it: the helper is then listed in System Settings ▸ General ▸ Login Items, off, and `status` reads
    /// `.requiresApproval`. That is the normal first step, not a failure, so it opens Login Items instead.
    static func turnOn() throws {
        do {
            try service.register()
        } catch {
            switch service.status {
            case .requiresApproval, .enabled: break
            default: throw error
            }
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// Unregisters the helper: launchd stops it and forgets it. Nothing else of it stays behind.
    static func turnOff() async {
        try? await service.unregister()
    }

    static func openApproval() { SMAppService.openSystemSettingsLoginItems() }

    /// The batch installer's way to the helper: only while the switch is on and the helper is approved.
    static let runner = SocketAdminRunner(
        socketPath: socket,
        isAvailable: { UserDefaults.standard.bool(forKey: defaultsKey) && SMAppService.daemon(plistName: plistName).status == .enabled },
        notRunning: "MacPeek's admin helper isn't running on this Mac. Turn on MacPeek ▸ Settings ▸ Remote Management ▸ Allow admin installs, and approve it in System Settings ▸ General ▸ Login Items.")

    /// Batches for Remote management, with items that need administrator rights going to the helper.
    static func batchRunner() -> BatchRunner { BatchRunner(installer: SystemBatchInstaller(admin: runner)) }
}
#endif
