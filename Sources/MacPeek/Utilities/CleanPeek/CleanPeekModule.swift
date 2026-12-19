#if os(macOS)
import SwiftUI
import MacPeekCore

/// CleanPeek as a MacPeek utility. Opening it scans if the last scan is older than six hours; the launcher row shows what
/// the last scan found without starting one.
@MainActor
final class CleanPeekModule: UtilityModule {
    let info = UtilityCatalog.cleanPeek
    private let store: CleanStore
    private let settings: AppSettings

    init(store: CleanStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    func launcherSummary() async -> String? { await store.summary() }
    func didAppear() { store.start() }
    func didDisappear() { store.stop() }

    func makeView() -> AnyView {
        AnyView(CleanPeekView().environmentObject(store).environmentObject(settings))
    }
}
#endif
