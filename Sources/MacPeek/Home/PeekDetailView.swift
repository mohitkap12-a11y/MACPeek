#if os(macOS)
import SwiftUI
import PeekKit

/// An installed peek, full size: each of its widgets rendered for the detail surface, refreshed while on screen.
struct PeekDetailView: View {
    let id: String
    @EnvironmentObject private var peeks: PeekController
    @EnvironmentObject private var router: UtilityRouter
    @EnvironmentObject private var home: HomeModel
    @State private var rendered: [String: PeekHost.Rendered] = [:]

    private var peek: InstalledPeek? { peeks.installed.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 0) {
            PeekHeader(title: peek?.manifest.name ?? id, subtitle: peek?.manifest.summary, onBack: { router.back() }) {
                Button { router.openSettings?(.peeks) } label: { Image(systemName: "slider.horizontal.3") }
                    .help("Manage this peek")
            }
            Divider()
            if let peek, peek.isRunnable {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(peek.manifest.widgets) { widget in
                            let size = widget.sizes.max() ?? .l
                            VStack(alignment: .leading, spacing: 8) {
                                SectionLabel(text: widget.title.uppercased())
                                if let result = rendered[widget.id] {
                                    PeekCardStack(cards: result.cards, size: size) { tool, arguments in
                                        home.perform(peek: id, tool: tool, arguments: arguments, itemID: "")
                                        Task { await refresh(peek) }
                                    }
                                    if let error = result.error {
                                        Text(error).font(.caption).foregroundStyle(PeekTheme.red)
                                    }
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                            }
                            .themedCard(radius: 14, padding: 12)
                        }
                    }
                    .padding(12)
                }
                .task {
                    while !Task.isCancelled {
                        await refresh(peek)
                        let seconds = peek.manifest.widgets.compactMap(\.refresh).min() ?? 5
                        try? await Task.sleep(nanoseconds: UInt64(max(seconds, 1) * 1_000_000_000))
                    }
                }
            } else {
                EmptyState(symbol: "puzzlepiece.extension", title: peek == nil ? "Peek not installed" : "Peek is off",
                           message: peek == nil ? "It may have been removed." : "Review and enable it in Settings → Peeks.",
                           actionTitle: "Open Settings", action: { router.openSettings?(.peeks) })
            }
        }
    }

    private func refresh(_ peek: InstalledPeek) async {
        for widget in peek.manifest.widgets {
            let size = widget.sizes.max() ?? .l
            rendered[widget.id] = await peeks.host.render(peek: peek.id, widget: widget.id, size: size, surface: .detail)
        }
    }
}
#endif
