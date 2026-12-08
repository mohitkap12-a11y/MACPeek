#if os(macOS)
import SwiftUI
import PeekKit
import HomeKit

/// Add a widget: every widget of every enabled peek, grouped by peek, with its sizes. Already-added ones are marked.
struct WidgetGallery: View {
    @EnvironmentObject private var home: HomeModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var peeks: [PeekManifest] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return home.catalog.filter { !$0.widgets.isEmpty }.compactMap { manifest in
            guard !q.isEmpty else { return manifest }
            if manifest.name.lowercased().contains(q) { return manifest }
            var filtered = manifest
            filtered.widgets = manifest.widgets.filter { $0.title.lowercased().contains(q) }
            return filtered.widgets.isEmpty ? nil : filtered
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Add a widget").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            SearchField(text: $query, prompt: "Search widgets…")
                .themedCard(radius: 10, padding: 0)
                .padding(.horizontal, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(peeks, id: \.id) { manifest in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: manifest.icon).foregroundStyle(PeekTheme.accent)
                                Text(manifest.name).font(.system(size: 12.5, weight: .semibold))
                                if manifest.entry != nil {
                                    Text("PEEK").font(.system(size: 9, weight: .bold)).foregroundStyle(PeekTheme.pillText)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(PeekTheme.pillBackground, in: Capsule())
                                }
                            }
                            ForEach(manifest.widgets) { widget in
                                GalleryRow(peek: manifest.id, widget: widget)
                            }
                        }
                    }
                    if peeks.isEmpty {
                        Text("No widgets match.").font(.caption).foregroundStyle(PeekTheme.muted)
                            .frame(maxWidth: .infinity).padding(.vertical, 30)
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 360, height: 520)
        .themedGround()
    }
}

private struct GalleryRow: View {
    let peek: String
    let widget: PeekManifest.Widget
    @EnvironmentObject private var home: HomeModel

    var body: some View {
        let added = home.layout.contains(peek: peek, widget: widget.id)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(widget.title).font(.system(size: 12))
                Text(widget.sizes.sorted().map { $0.rawValue.uppercased() }.joined(separator: " · "))
                    .font(.system(size: 10.5, design: .rounded)).foregroundStyle(PeekTheme.muted)
            }
            Spacer()
            if added {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(PeekTheme.green).help("On Home")
            }
            Menu {
                ForEach(widget.sizes.sorted(), id: \.self) { size in
                    Button(size.title) { home.add(peek: peek, widget: widget, size: size) }
                }
            } label: {
                Label("Add", systemImage: "plus")
            } primaryAction: {
                home.add(peek: peek, widget: widget)
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .themedCard(radius: 10, padding: 0)
    }
}
#endif
