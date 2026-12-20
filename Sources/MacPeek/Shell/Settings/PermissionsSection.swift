#if os(macOS)
import AppKit
import CleanPeekKit
import ServiceManagement
import SwiftUI
@preconcurrency import UserNotifications

/// The macOS permissions MacPeek uses, why, and whether each is given. Only what MacPeek really uses is listed: it
/// needs no Accessibility, Screen Recording, Location, Microphone or Camera access, so those never appear here.
@MainActor
final class PermissionsModel: ObservableObject {
    enum State: Equatable {
        /// Given: the feature that needs it works.
        case ready
        /// Not given yet; the row offers a button.
        case off
        /// macOS has not asked yet (notifications only).
        case notAsked
        /// An administrator still has to approve it (the admin helper).
        case waiting
        /// Not needed with the current settings.
        case notInUse
        /// macOS gave no answer we can read.
        case unknown
    }

    @Published private(set) var notifications: State = .unknown
    @Published private(set) var fullDiskAccess: State = .unknown
    @Published private(set) var adminHelper: State = .unknown
    private var observer: NSObjectProtocol?
    private let isPreview: Bool

    init(preview: (notifications: State, fullDiskAccess: State, adminHelper: State)? = nil) {
        isPreview = preview != nil
        if let preview {
            notifications = preview.notifications
            fullDiskAccess = preview.fullDiskAccess
            adminHelper = preview.adminHelper
        }
    }

    /// Reads every permission now, and again whenever MacPeek comes back to the front (after System Settings).
    func start() {
        guard !isPreview else { return }
        refresh()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    func refresh() {
        guard !isPreview else { return }
        switch FullDiskAccess.check() {
        case true?: fullDiskAccess = .ready
        case false?: fullDiskAccess = .off
        case nil: fullDiskAccess = .unknown
        }
        switch AdminInstallsHelper.status {
        case .on: adminHelper = .ready
        case .needsApproval: adminHelper = .waiting
        case .off: adminHelper = .notInUse
        case .unavailable: adminHelper = .unknown
        }
        // UNUserNotificationCenter needs a real app bundle (not `swift run`).
        guard Bundle.main.bundleIdentifier != nil else { notifications = .unknown; return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let state: State
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: state = .ready
            case .notDetermined: state = .notAsked
            case .denied: state = .off
            @unknown default: state = .unknown
            }
            Task { @MainActor in self.notifications = state }
        }
    }

    func allowNotifications() {
        guard notifications == .notAsked else { SystemSettingsOpener.open(.notifications); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in
            Task { @MainActor in self.refresh() }
        }
    }
}

@MainActor
struct PermissionsSection: View {
    @StateObject private var model: PermissionsModel

    init() {
        _model = StateObject(wrappedValue: PermissionsModel())
    }

    init(model: PermissionsModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        Section {
            PermissionRow(symbol: "bell.badge", title: "Notifications", state: model.notifications,
                          reason: "So MacPeek can tell you when something needs a look: an alert such as a process stuck at high CPU, memory pressure or the startup disk almost full, and a port it freed. Without it, alerts still collect in MacPeek's Alerts list.",
                          action: action(for: model.notifications, off: "Open Notifications…", notAsked: "Allow…") { model.allowNotifications() })
            PermissionRow(symbol: "internaldrive", title: "Full Disk Access", state: model.fullDiskAccess,
                          reason: "Optional, for CleanPeek. It lets CleanPeek also look in Downloads, Desktop, Documents, the Trash, Mail attachments and iPhone backups. Without it CleanPeek leaves those folders alone, so macOS never has to ask. CleanPeek reads names, sizes and dates, opens a file only to compare possible duplicates, and nothing leaves this Mac.",
                          action: action(for: model.fullDiskAccess, off: "Open Full Disk Access…") { SystemSettingsOpener.open(.fullDiskAccess) })
            PermissionRow(symbol: "lock.shield", title: "Admin installs helper", state: model.adminHelper,
                          reason: "Only for MacPeek Remote's Allow admin installs (Settings ▸ Remote Management). It lets a batch install macOS updates and apps that need an administrator. An administrator approves it once in Login Items; turning the switch off removes it.",
                          action: model.adminHelper == .waiting
                              ? PermissionRow.Action(title: "Open Login Items…") { SMAppService.openSystemSettingsLoginItems() } : nil)
        } header: {
            Text("Permissions")
        } footer: {
            SettingsFootnote("MacPeek asks macOS for nothing else: no Accessibility, Screen Recording, Location, Microphone or Camera. Changes you make in System Settings show here when you come back.")
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    private func action(for state: PermissionsModel.State, off: String, notAsked: String? = nil,
                        _ run: @escaping () -> Void) -> PermissionRow.Action? {
        switch state {
        case .off: return PermissionRow.Action(title: off, run: run)
        case .notAsked: return PermissionRow.Action(title: notAsked ?? off, run: run)
        default: return nil
        }
    }
}

struct PermissionRow: View {
    struct Action {
        let title: String
        let run: () -> Void
    }

    let symbol: String
    let title: String
    let state: PermissionsModel.State
    let reason: String
    let action: Action?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: symbol, size: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    StatusBadge(text: badge.text, tone: badge.tone)
                }
                Text(reason).font(.system(size: 12)).foregroundStyle(PeekTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let action {
                    Button(action.title, action: action.run).controlSize(.small).padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title): \(badge.text)")
    }

    private var badge: (text: String, tone: StatusBadge.Tone) {
        switch state {
        case .ready: return ("Ready", .good)
        case .off: return ("Off", .warning)
        case .notAsked: return ("Not asked yet", .neutral)
        case .waiting: return ("Waiting for approval", .warning)
        case .notInUse: return ("Not in use", .neutral)
        case .unknown: return ("Unknown", .neutral)
        }
    }
}
#endif
