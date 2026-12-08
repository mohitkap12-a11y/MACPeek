#if os(macOS)
import SwiftUI

/// The popover content: a router over the launcher, utility screens, manager, settings and about.
struct MainPopoverView: View {
    @EnvironmentObject private var router: UtilityRouter
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Group {
            switch router.route {
            case .launcher: HomeView()
            case .allPeeks: LauncherView()
            case .utility(let id): UtilityContainerView(id: id)
            case .peek(let id): PeekDetailView(id: id)
            case .manage: UtilityManagerView()
            case .settings: HomeView() // Settings open in their own window.
            case .remote: RemoteManagementView()
            case .about: AboutView()
            case .support: SupportView()
            case .alerts: AlertsView()
            case .history: HistoryView()
            }
        }
        .frame(width: 380, height: 640)
        .themedGround()
        .preferredColorScheme(settings.appearance.colorScheme)
        // A look change redraws everything, so every screen picks up the new colours at once.
        .id(settings.lookVersion)
        .tint(PeekTheme.accent)
        .animation(.easeOut(duration: 0.12), value: router.route)
        .background(
            Button("") { router.go(.settings) }.keyboardShortcut(",", modifiers: .command).opacity(0).accessibilityHidden(true)
        )
    }
}
#endif
