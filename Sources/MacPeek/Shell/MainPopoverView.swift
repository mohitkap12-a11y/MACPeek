#if os(macOS)
import SwiftUI

/// The popover content: a router over the launcher, utility screens, manager and about. Settings has its own window.
struct MainPopoverView: View {
    @EnvironmentObject private var router: UtilityRouter
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Group {
            switch router.route {
            case .launcher: LauncherView()
            case .utility(let id): UtilityContainerView(id: id)
            case .manage: UtilityManagerView()
            case .about: AboutView()
            case .support: SupportView()
            case .alerts: AlertsView()
            case .history: HistoryView()
            }
        }
        .frame(width: 380, height: 640)
        .background(Color.peekBackground)
        .preferredColorScheme(settings.appearance.colorScheme)
        .tint(PeekTheme.accent)
        .animation(.easeOut(duration: 0.12), value: router.route)
    }
}
#endif
