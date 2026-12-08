#if os(macOS)
import SwiftUI
import PeekKit
import MacPeekCore

/// ⌘K: one search over peeks (built-in utilities and installed peeks), Home widgets to add, and MacPeek's screens.
/// ↑↓ to pick, Return to open, Esc to close.
struct CommandPalette: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var registry: UtilityRegistry
    @EnvironmentObject private var router: UtilityRouter
    @EnvironmentObject private var peeks: PeekController
    @EnvironmentObject private var home: HomeModel
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    struct Entry: Identifiable {
        let id: String
        let icon: String
        let title: String
        let subtitle: String
        let kind: String
        let run: @MainActor () -> Void
    }

    private var entries: [Entry] {
        var all: [Entry] = []
        for info in registry.enabledUtilities {
            all.append(Entry(id: "u." + info.id, icon: info.icon, title: info.name, subtitle: info.tagline, kind: "Peek") {
                router.go(.utility(info.id))
            })
        }
        for peek in peeks.installed where peek.isRunnable {
            all.append(Entry(id: "p." + peek.id, icon: peek.manifest.icon, title: peek.manifest.name,
                             subtitle: peek.manifest.summary, kind: "Peek") { router.go(.peek(peek.id)) })
        }
        for manifest in home.catalog {
            for widget in manifest.widgets where !home.layout.contains(peek: manifest.id, widget: widget.id) {
                all.append(Entry(id: "w.\(manifest.id).\(widget.id)", icon: "plus.square.on.square",
                                 title: "Add \(widget.title) to Home", subtitle: manifest.name, kind: "Widget") {
                    home.add(peek: manifest.id, widget: widget)
                })
            }
        }
        let screens: [(String, String, String, Route)] = [
            ("alerts", "bell", "Alerts", .alerts), ("history", "chart.xyaxis.line", "History", .history),
            ("settings", "gearshape", "Settings", .settings), ("remote", "iphone.and.arrow.forward", "Remote management", .remote),
            ("all", "square.grid.2x2", "All peeks", .allPeeks), ("about", "info.circle", "About MacPeek", .about),
        ]
        for (id, icon, title, route) in screens {
            all.append(Entry(id: "s." + id, icon: icon, title: title, subtitle: "MacPeek", kind: "Screen") { router.go(route) })
        }
        all.append(Entry(id: "a.edit", icon: "slider.horizontal.3", title: "Edit Home", subtitle: "Move, resize and remove widgets",
                         kind: "Action") { home.isEditing = true })
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all.filter { $0.kind != "Widget" } }
        return all.filter { $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) }
    }

    var body: some View {
        let results = entries
        ZStack(alignment: .top) {
            Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(PeekTheme.muted)
                    TextField("Search peeks, widgets, settings…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($focused)
                        .onSubmit { run(results) }
                        .onChange(of: query) { _ in selection = 0 }
                    Text("esc").font(.system(size: 10, weight: .medium)).foregroundStyle(PeekTheme.muted)
                }
                .padding(12)
                Rectangle().fill(PeekTheme.hairline).frame(height: 1)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, entry in
                                Button { selection = index; run(results) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: entry.icon).frame(width: 18).foregroundStyle(PeekTheme.accent)
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(entry.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                            Text(entry.subtitle).font(.system(size: 10.5)).foregroundStyle(PeekTheme.muted).lineLimit(1)
                                        }
                                        Spacer()
                                        Text(entry.kind).font(.system(size: 10)).foregroundStyle(PeekTheme.muted)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(index == selection ? PeekTheme.accentTile : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(index)
                            }
                            if results.isEmpty {
                                Text("Nothing matches “\(query)”").font(.caption).foregroundStyle(PeekTheme.muted).padding(20)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: selection) { proxy.scrollTo($0) }
                }
                .frame(maxHeight: 360)
            }
            .themedCard(radius: 14, padding: 0)
            .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
            .padding(.horizontal, 14)
            .padding(.top, 52)
        }
        .background(
            Group {
                Button("") { close() }.keyboardShortcut(.cancelAction)
                Button("") { selection = max(selection - 1, 0) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("") { selection = min(selection + 1, max(results.count - 1, 0)) }.keyboardShortcut(.downArrow, modifiers: [])
            }
            .opacity(0).accessibilityHidden(true)
        )
        .onAppear { focused = true }
    }

    private func run(_ results: [Entry]) {
        guard results.indices.contains(selection) else { return }
        let entry = results[selection]
        close()
        entry.run()
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.12)) { isPresented = false }
    }
}
#endif
