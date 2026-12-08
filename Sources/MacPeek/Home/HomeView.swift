#if os(macOS)
import SwiftUI
import PeekKit
import HomeKit
import MacPeekCore
import VitalsKit

/// The main screen: header (title, ⌘K search, alerts bell, settings), a review banner for a new peek, and the 4-column
/// Home grid of widgets. Edit mode moves (drag or arrows), resizes (S M L W XL) and removes widgets, and adds new ones.
struct HomeView: View {
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var peeks: PeekController
    @EnvironmentObject private var router: UtilityRouter
    @EnvironmentObject private var registry: UtilityRegistry
    @EnvironmentObject private var monitor: VitalsMonitor
    @EnvironmentObject private var settings: AppSettings
    @State private var searching = false
    @State private var addingWidget = false

    static let spacing: CGFloat = 8
    static let padding: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            header
            if let peek = peeks.pendingReview { ReviewBanner(peek: peek) }
            ScrollView {
                VStack(spacing: 10) {
                    if home.layout.items.isEmpty {
                        EmptyState(symbol: "square.grid.2x2", title: "Home is empty",
                                   message: "Add widgets from MacPeek's peeks and the ones you install.",
                                   actionTitle: "Add a widget", action: { addingWidget = true })
                            .frame(height: 300)
                    } else {
                        HomeGrid()
                    }
                }
                .padding(.horizontal, Self.padding)
                .padding(.bottom, 12)
            }
            RemoteIntroRow()
            footer
        }
        .themedGround()
        .overlay(alignment: .bottom) { toast }
        .overlay {
            if searching {
                CommandPalette(isPresented: $searching)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $addingWidget) { WidgetGallery() }
        .background(
            // ⌘K opens search from anywhere on Home; ⌘E toggles editing.
            Group {
                Button("") { withAnimation(.easeOut(duration: 0.12)) { searching = true } }.keyboardShortcut("k", modifiers: .command)
                Button("") { withAnimation { home.isEditing.toggle() } }.keyboardShortcut("e", modifiers: .command)
            }
            .opacity(0).accessibilityHidden(true)
        )
        .onAppear { home.start() }
        .onDisappear {
            home.stop()
            home.isEditing = false
        }
    }

    private var unseenAlerts: Int {
        monitor.recentAlerts.filter { $0.time > monitor.alertsSeenAt }.count
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PeekTheme.accentFill)
                .accessibilityHidden(true)
            Text("MacPeek").font(.system(size: 16, weight: .semibold))
            Spacer()
            SearchPill { withAnimation(.easeOut(duration: 0.12)) { searching = true } }
            HeaderIconButton(symbol: "bell", label: unseenAlerts > 0 ? "Alerts, \(unseenAlerts) new" : "Alerts",
                             badge: unseenAlerts) { router.go(.alerts) }
            HeaderIconButton(symbol: "gearshape", label: "Settings") { router.go(.settings) }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if home.isEditing {
                Button { addingWidget = true } label: { Label("Add widget", systemImage: "plus") }
                Button("Reset") { home.reset() }.help("Go back to MacPeek's standard Home")
                Spacer()
                Button("Done") { withAnimation { home.isEditing = false } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else {
                Button { router.go(.allPeeks) } label: { Label("All peeks", systemImage: "square.grid.2x2") }
                Button { withAnimation { home.isEditing = true } } label: { Label("Edit Home", systemImage: "slider.horizontal.3") }
                Spacer()
                Button { router.go(.support) } label: { Image(systemName: "heart") }.help("Support MacPeek")
                Button("About") { router.go(.about) }
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12))
        .foregroundStyle(PeekTheme.muted)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .overlay(alignment: .top) { Rectangle().fill(PeekTheme.hairline).frame(height: 1) }
    }

    @ViewBuilder private var toast: some View {
        if let toast = home.toast {
            HStack(spacing: 6) {
                Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(toast.isError ? PeekTheme.red : PeekTheme.green)
                Text(toast.text).font(.system(size: 12)).lineLimit(2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(PeekTheme.border))
            .padding(.bottom, 48)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

// MARK: - Grid

/// The 4-column snap grid. Tiles are placed absolutely from their column and row, so the layout is exactly the one
/// stored (and the one agents edit with home_move).
struct HomeGrid: View {
    /// The grid's width: the popover's, or Settings → Home's preview.
    var width: CGFloat = 380 - HomeView.padding * 2
    @EnvironmentObject private var home: HomeModel
    @State private var dragging: String?
    @State private var dragOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            let cell = (geometry.size.width - HomeView.spacing * CGFloat(HomeLayout.columns - 1)) / CGFloat(HomeLayout.columns)
            ZStack(alignment: .topLeading) {
                if home.isEditing { gridGuides(cell: cell) }
                ForEach(home.layout.items) { item in
                    WidgetTile(item: item, editing: home.isEditing)
                        .frame(width: span(item.size.columns, cell), height: span(item.size.rows, cell))
                        .offset(x: CGFloat(item.column) * (cell + HomeView.spacing), y: CGFloat(item.row) * (cell + HomeView.spacing))
                        .offset(dragging == item.id ? dragOffset : .zero)
                        .zIndex(dragging == item.id ? 1 : 0)
                        .gesture(home.isEditing ? drag(item, cell: cell) : nil)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: home.layout)
        }
        .frame(height: height)
    }

    /// The grid is square-celled: width / 4 per row.
    private var height: CGFloat {
        let cell = (width - HomeView.spacing * 3) / 4
        let rows = CGFloat(max(home.layout.rowCount + (home.isEditing ? 1 : 0), 1))
        return rows * cell + (rows - 1) * HomeView.spacing
    }

    private func span(_ count: Int, _ cell: CGFloat) -> CGFloat {
        CGFloat(count) * cell + CGFloat(count - 1) * HomeView.spacing
    }

    private func gridGuides(cell: CGFloat) -> some View {
        let rows = home.layout.rowCount + 1
        return ForEach(0..<(rows * HomeLayout.columns), id: \.self) { index in
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(PeekTheme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .frame(width: cell, height: cell)
                .offset(x: CGFloat(index % HomeLayout.columns) * (cell + HomeView.spacing),
                        y: CGFloat(index / HomeLayout.columns) * (cell + HomeView.spacing))
        }
    }

    private func drag(_ item: HomeItem, cell: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                dragging = item.id
                dragOffset = value.translation
            }
            .onEnded { value in
                let step = cell + HomeView.spacing
                let column = min(max(item.column + Int((value.translation.width / step).rounded()), 0), HomeLayout.columns - item.size.columns)
                let row = max(item.row + Int((value.translation.height / step).rounded()), 0)
                dragging = nil
                dragOffset = .zero
                if column != item.column || row != item.row { home.move(item.id, toColumn: column, row: row) }
            }
    }
}

/// One widget: its cards, a tap opens its peek; in edit mode, size, move and remove controls.
private struct WidgetTile: View {
    let item: HomeItem
    let editing: Bool
    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var router: UtilityRouter
    @EnvironmentObject private var registry: UtilityRegistry
    @State private var hovering = false

    private var title: String {
        home.widget(item)?.title ?? item.widget
    }

    var body: some View {
        let tile = home.tiles[item.id]
        ZStack(alignment: .topTrailing) {
            Group {
                if let tile, !tile.cards.isEmpty {
                    PeekCardStack(cards: tile.cards, size: item.size) { tool, arguments in
                        home.perform(peek: item.peek, tool: tool, arguments: arguments, itemID: item.id)
                    }
                } else if let error = tile?.error {
                    PeekCardStack(cards: [.notice(.init(text: error, tone: .bad))], size: item.size)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(PeekTheme.muted)
                        RoundedRectangle(cornerRadius: 4).fill(PeekTheme.track).frame(height: 18).frame(maxWidth: 60)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .redacted(reason: .placeholder)
                }
            }
            .padding(item.size == .s ? 9 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .themedCard(radius: 14, padding: 0)
            .overlay(alignment: .bottomTrailing) {
                if let error = tile?.error, !(tile?.cards.isEmpty ?? true) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(PeekTheme.amber).padding(6).help(error)
                }
            }
            .scaleEffect(hovering && !editing ? 1.01 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .onTapGesture { if !editing { open() } }
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)

            if editing { editControls }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityAction(named: Text("Open")) { open() }
    }

    private var editControls: some View {
        HStack(spacing: 2) {
            Menu {
                ForEach(home.widget(item)?.sizes.sorted() ?? [item.size], id: \.self) { size in
                    Button {
                        home.resize(item.id, to: size)
                    } label: {
                        if size == item.size { Label(size.title, systemImage: "checkmark") } else { Text(size.title) }
                    }
                }
                Divider()
                Button("Move earlier") { home.shift(item.id, by: -1) }
                Button("Move later") { home.shift(item.id, by: 1) }
            } label: {
                Text(item.size.rawValue.uppercased()).font(.system(size: 10, weight: .bold)).frame(width: 22, height: 20)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Size and position")
            Button { home.remove(item.id) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Remove from Home")
            .accessibilityLabel("Remove \(title)")
        }
        .padding(3)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(PeekTheme.border))
        .padding(5)
    }

    /// A built-in peek opens its utility screen; MacPeek's own widgets open History or Alerts; others open the peek.
    private func open() {
        if registry.module(for: item.peek) != nil { router.go(.utility(item.peek)); return }
        if item.peek == BuiltinPeeks.systemID {
            switch item.widget {
            case "history": router.go(.history)
            case "alerts": router.go(.alerts)
            default: break
            }
            return
        }
        if BuiltinPeeks.manifest(for: item.peek) == nil { router.go(.peek(item.peek)) }
    }
}

// MARK: - Header controls

private struct SearchPill: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
                Text("Search").font(.system(size: 11.5))
                Text("⌘K").font(.system(size: 10, weight: .medium, design: .rounded))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(PeekTheme.track, in: RoundedRectangle(cornerRadius: 4))
            }
            .foregroundStyle(PeekTheme.muted)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Color.primary.opacity(hovering ? 0.08 : 0.04), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Search peeks, widgets and actions (⌘K)")
        .accessibilityLabel("Search")
    }
}

struct HeaderIconButton: View {
    let symbol: String
    let label: String
    var badge = 0
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(PeekTheme.muted)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 9 ? "9+" : "\(badge)")
                            .font(.system(size: 9, weight: .bold)).monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 15, minHeight: 15)
                            .background(PeekTheme.red, in: Capsule())
                            .offset(x: 3, y: -2)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - New peek banner

/// "New peek ready · Review permissions · Enable" after an agent (or the CLI) installs a peek.
private struct ReviewBanner: View {
    let peek: InstalledPeek
    @EnvironmentObject private var peeks: PeekController
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(PeekTheme.accent)
                VStack(alignment: .leading, spacing: 0) {
                    Text("New peek ready: \(peek.manifest.name)").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text("by \(peek.manifest.author ?? "unknown author") · v\(peek.manifest.version)").font(.system(size: 10.5)).foregroundStyle(PeekTheme.muted)
                }
                Spacer()
                Button(expanded ? "Hide" : "Review") { withAnimation { expanded.toggle() } }
                    .buttonStyle(.borderless).font(.system(size: 11.5))
                Button("Enable") { peeks.approve(peek.id) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
            if expanded {
                let permissions = peek.pendingPermissions.isEmpty ? peek.manifest.permissions : peek.pendingPermissions
                if permissions.isEmpty {
                    Text("Asks for no permissions: it can only read what macOS shows any app, and keep files in its own folder.")
                        .font(.system(size: 11)).foregroundStyle(PeekTheme.muted)
                } else {
                    ForEach(permissions.descriptions, id: \.self) { line in
                        Label(line, systemImage: "checkmark.shield").font(.system(size: 11))
                    }
                }
                HStack {
                    Button("Not now") { peeks.pendingReview = nil }
                    Button("Remove", role: .destructive) { peeks.uninstall(peek.id) }
                }
                .buttonStyle(.borderless).font(.system(size: 11))
            }
        }
        .padding(10)
        .themedCard(radius: 12, padding: 0)
        .padding(.horizontal, HomeView.padding)
        .padding(.bottom, 8)
    }
}
#endif
