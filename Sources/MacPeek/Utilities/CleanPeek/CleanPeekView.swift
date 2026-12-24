#if os(macOS)
import SwiftUI
import MacPeekCore
import CleanPeekKit

/// CleanPeek's screen: the startup disk and what a clean would give back, then each group of things that can go, with
/// safe items ticked. Cleaning asks once, saying what is deleted for good and what goes to the Trash.
struct CleanPeekView: View {
    @EnvironmentObject private var store: CleanStore
    @EnvironmentObject private var settings: AppSettings
    @State private var confirming = false
    @State private var showingLog = false

    var body: some View {
        VStack(spacing: 0) {
            if let banner = store.banner { BannerView(banner: banner) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    DiskSummaryCard()
                    if store.report.fullDiskAccess == false { FullDiskAccessNote() }
                    content
                    if showingLog { RunLog() }
                }
                .padding(12)
            }
            .frame(maxHeight: .infinity)
            Divider()
            footer
        }
        .onAppear { store.start() }
        .onDisappear { store.stop() }
    }

    @ViewBuilder private var content: some View {
        let report = store.report
        if report.items.isEmpty && report.isScanning {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking through \(report.phase ?? "your Mac")…").font(.caption).foregroundStyle(PeekTheme.muted)
                Text("The first scan takes up to a minute. Nothing is removed until you choose.").font(.caption2).foregroundStyle(PeekTheme.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else if report.items.isEmpty && report.hasScanned {
            EmptyState(symbol: "checkmark.seal", title: "Nothing to clean",
                       message: "CleanPeek found no caches, developer files or large files worth removing.")
        } else {
            ForEach(report.categories.filter { !report.listedItems(in: $0).isEmpty }) { category in CategorySection(category: category) }
            if !report.blockedItems.isEmpty { BlockedSection() }
            if !report.notes.isEmpty || !report.skipped.isEmpty { NotesSection() }
        }
    }

    @ViewBuilder private var footer: some View {
        let estimate = store.estimate
        VStack(spacing: 6) {
            if confirming {
                KillConfirmationView(title: confirmText(estimate), confirmLabel: "Clean", destructive: true,
                                     onCancel: { confirming = false },
                                     onConfirm: { confirming = false; store.clean() })
            } else {
                HStack(spacing: 8) {
                    Menu {
                        Button("Tick recommended") { store.selectRecommended() }
                        Button("Untick all") { store.selectNone() }
                        Divider()
                        Button("Scan again") { store.rescan() }.disabled(store.report.isScanning)
                        Picker("Clean safe items automatically", selection: $settings.cleanSchedule.frequency) {
                            ForEach(CleanSchedule.Frequency.allCases) { Text($0.title).tag($0) }
                        }
                        Divider()
                        Button(showingLog ? "Hide recent cleans" : "Show recent cleans") { showingLog.toggle() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Selection, scan and schedule")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(estimate.itemCount == 0 ? "Nothing ticked" : "\(estimate.itemCount) \(estimate.itemCount == 1 ? "item" : "items") · \(CleanBytes.text(estimate.totalBytes))")
                            .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        Text(scheduleText).font(.caption2).foregroundStyle(PeekTheme.muted)
                    }
                    Spacer()
                    if store.isCleaning { ProgressView().controlSize(.small) }
                    Button("Clean…") { confirming = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(estimate.itemCount == 0 || store.isCleaning || store.report.isScanning)
                        .help(store.report.isScanning ? "Wait for the scan to finish." : "Remove the ticked items")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var scheduleText: String {
        switch settings.cleanSchedule.frequency {
        case .off: return "Local only · nothing is removed until you choose"
        case .weekly: return "Safe items are cleaned weekly"
        case .monthly: return "Safe items are cleaned monthly"
        }
    }

    private func confirmText(_ estimate: CleanEstimate) -> String {
        var parts: [String] = []
        if estimate.freedBytes > 0 { parts.append("delete \(CleanBytes.text(estimate.freedBytes)) for good") }
        if estimate.trashedBytes > 0 { parts.append("move \(CleanBytes.text(estimate.trashedBytes)) to the Trash") }
        let text = parts.joined(separator: " and ")
        let question = text.prefix(1).uppercased() + text.dropFirst() + "?"
        return estimate.emptiesTrash ? question + " The Trash is emptied last, with everything in it." : question
    }
}

/// The startup disk now, and after the ticked items are removed.
private struct DiskSummaryCard: View {
    @EnvironmentObject private var store: CleanStore

    var body: some View {
        let report = store.report
        let estimate = store.estimate
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(report.volume?.name ?? "Startup disk").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if let volume = report.volume, volume.availableBytes < 10_000_000_000 { StatusBadge(text: "Low space", tone: .warning) }
                if report.isScanning, report.hasScanned {
                    ProgressView().controlSize(.mini)
                    Text("Scanning \(report.phase ?? "")…").font(.caption2).foregroundStyle(PeekTheme.muted).lineLimit(1)
                }
            }
            if let volume = report.volume, volume.totalBytes > 0 {
                let total = Double(volume.totalBytes)
                let freed = min(Double(estimate.freedBytes), Double(volume.usedBytes))
                SegmentedBar(parts: [
                    .init(fraction: (Double(volume.usedBytes) - freed) / total, color: PeekTheme.accent),
                    .init(fraction: freed / total, color: PeekTheme.green),
                ], height: 12)
                HStack(alignment: .firstTextBaseline) {
                    figure("Free now", CleanBytes.text(volume.availableBytes), color: .primary)
                    if report.hasScanned {
                        Spacer()
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(PeekTheme.muted)
                        Spacer()
                        figure("After cleaning", CleanBytes.text(estimate.availableAfterBytes ?? volume.availableBytes), color: PeekTheme.green)
                    } else {
                        Spacer()
                    }
                }
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 2) {
                    if estimate.trashedBytes > 0 {
                        Text("Plus \(CleanBytes.text(estimate.trashedBytes)) once you empty the Trash.")
                    }
                    if volume.purgeableBytes > 1_000_000_000 {
                        Text("macOS can also free \(CleanBytes.text(volume.purgeableBytes)) by itself when it needs to.")
                    }
                    if report.hasScanned {
                        Text("Safe to remove: \(CleanBytes.text(report.recommendedBytes)) of \(CleanBytes.text(report.removableBytes)) found.")
                    }
                }
                .font(.caption)
                .foregroundStyle(PeekTheme.muted)
            }
        }
        .peekCard()
    }

    private func figure(_ label: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(PeekTheme.muted)
            Text(value).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(color)
        }
    }
}

private struct FullDiskAccessNote: View {
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield").foregroundStyle(PeekTheme.amber)
            VStack(alignment: .leading, spacing: 4) {
                Text("Downloads, Desktop, Documents, the Trash, Mail attachments and iPhone backups need Full Disk Access. Without it CleanPeek leaves them alone, so macOS never has to ask.")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                Button("Open Full Disk Access settings…") { SystemSettingsOpener.open(.fullDiskAccess) }
                    .buttonStyle(.borderless).font(.caption)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(PeekTheme.noteBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PeekTheme.noteBorder))
    }
}

/// A tick box that can show "some".
struct TriStateBox: View {
    let state: Bool?
    var body: some View {
        Image(systemName: state == true ? "checkmark.square.fill" : (state == nil ? "minus.square.fill" : "square"))
            .font(.system(size: 14))
            .foregroundStyle(state == false ? PeekTheme.muted : PeekTheme.accent)
    }
}

private struct CategorySection: View {
    @EnvironmentObject private var store: CleanStore
    let category: CleanCategory

    private var items: [CleanItem] { store.report.listedItems(in: category).sorted { $0.sizeBytes > $1.sizeBytes } }
    private var isExpanded: Bool { store.expanded.contains(category) }

    var body: some View {
        let items = self.items
        let total = items.reduce(UInt64(0)) { $0 + $1.sizeBytes }
        let ticked = items.filter(store.isSelected).reduce(UInt64(0)) { $0 + $1.sizeBytes }
        let removable = items.contains(where: \.isRemovable)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if removable {
                    Button { store.setCategory(category, store.state(of: category) != true) } label: { TriStateBox(state: store.state(of: category)) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Tick all \(category.title)")
                }
                IconTile(symbol: category.symbol)
                VStack(alignment: .leading, spacing: 1) {
                    Text(category.title).font(.system(size: 13, weight: .semibold))
                    Text(ticked > 0 ? "\(CleanBytes.text(ticked)) ticked of \(CleanBytes.text(total))" : "\(items.count) \(items.count == 1 ? "item" : "items") · \(CleanBytes.text(total))")
                        .font(.caption).foregroundStyle(PeekTheme.muted).monospacedDigit()
                }
                Spacer()
                Button {
                    if isExpanded { store.expanded.remove(category) } else { store.expanded.insert(category) }
                } label: {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isExpanded ? "Hide items" : "Show items")
            }
            .contentShape(Rectangle())
            if isExpanded {
                Text(category.explanation).font(.caption).foregroundStyle(PeekTheme.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(items) { item in CleanItemRow(item: item) }
            }
        }
        .peekCard()
    }
}

private struct CleanItemRow: View {
    @EnvironmentObject private var store: CleanStore
    @EnvironmentObject private var router: UtilityRouter
    let item: CleanItem

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if item.isRemovable {
                Button { store.toggle(item) } label: { TriStateBox(state: store.isSelected(item)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tick \(item.title)")
            } else {
                Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(PeekTheme.muted)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(CleanBytes.text(item.sizeBytes)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                }
                Text(item.detail).font(.caption).foregroundStyle(PeekTheme.muted).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    StatusBadge(text: item.safety.title, tone: item.safety == .safe ? .good : (item.safety == .review ? .warning : .neutral))
                    if item.isRemovable {
                        Text(item.method == .trash ? "To Trash" : "Deletes for good").font(.caption2).foregroundStyle(PeekTheme.muted)
                    }
                    if item.note == nil, let date = item.lastUsed ?? (item.category == .largeFiles ? item.modified : nil) {
                        Text("Opened \(date, format: .relative(presentation: .named))").font(.caption2).foregroundStyle(PeekTheme.muted)
                    }
                    Spacer(minLength: 0)
                    if item.method == .openPeek, let target = item.target {
                        Button("Open \(UtilityCatalog.info(for: target)?.name ?? "Peek")") { router.go(.utility(target)) }
                            .buttonStyle(.borderless).font(.caption)
                    }
                    if let path = item.path, item.method != .openPeek {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .buttonStyle(.borderless).font(.caption)
                        .help("Show in Finder")
                        .accessibilityLabel("Show \(item.title) in Finder")
                    }
                }
                if let blocked = item.blocked {
                    Text(blocked.bytes > 0 ? "\(CleanBytes.text(blocked.bytes)) more can't be cleaned from here. See below." : "Some of it can't be cleaned from here. See below.")
                        .font(.caption2).foregroundStyle(PeekTheme.warningText).fixedSize(horizontal: false, vertical: true)
                }
                if let note = item.note {
                    Text(note).font(.caption2).foregroundStyle(PeekTheme.warningText).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(store.isSelected(item) ? 0.06 : 0.03), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }
}

/// What this account can't remove, set apart from everything that counts as free space, with the command that changes it.
private struct BlockedSection: View {
    @EnvironmentObject private var store: CleanStore
    @State private var copied: String?

    var body: some View {
        let items = store.report.blockedItems
        let total = items.reduce(UInt64(0)) { $0 + ($1.blocked?.bytes ?? 0) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lock.fill").foregroundStyle(PeekTheme.amber).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Can't be cleaned from here").font(.system(size: 13, weight: .semibold))
                    Text("Your account isn't allowed to remove these, so they're not counted above. Run the command, then check again.")
                        .font(.caption).foregroundStyle(PeekTheme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if total > 0 { Text(CleanBytes.text(total)).font(.system(size: 12, weight: .medium)).monospacedDigit() }
            }
            ForEach(items) { item in
                if let blocked = item.blocked { row(item, blocked) }
            }
            HStack {
                Spacer()
                Button("Check Again") { store.rescan() }.controlSize(.small).disabled(store.report.isScanning || store.isCleaning)
            }
        }
        .peekCard()
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PeekTheme.amber.opacity(0.5)))
    }

    private func row(_ item: CleanItem, _ blocked: CleanBlock) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                StatusBadge(text: blocked.reason.title, tone: .warning)
                Spacer(minLength: 4)
                Text(blocked.bytes > 0 ? CleanBytes.text(blocked.bytes) : "Size unknown").font(.system(size: 12)).monospacedDigit()
            }
            Text(blocked.reason.explanation).font(.caption).foregroundStyle(PeekTheme.muted).fixedSize(horizontal: false, vertical: true)
            if let path = item.path {
                Text(path).font(.caption2).foregroundStyle(PeekTheme.muted).lineLimit(1).truncationMode(.middle).help(path)
                if let command = blocked.reason.command(for: path) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(command).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(copied == item.id ? "Copied" : "Copy") { copy(command, item.id) }
                            .controlSize(.small)
                            .accessibilityLabel("Copy the command for \(item.title)")
                    }
                    .padding(6)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                    Text("Run it in Terminal. It deletes nothing.").font(.caption2).foregroundStyle(PeekTheme.muted)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
    }

    private func copy(_ command: String, _ id: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        copied = id
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copied == id { copied = nil }
        }
    }
}

private struct NotesSection: View {
    @EnvironmentObject private var store: CleanStore

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(text: "Notes")
            ForEach(store.report.notes, id: \.self) { Text($0) }
            ForEach(store.report.skipped) { skip in
                Text("\(skip.title): not read. \(reason(skip.reason))")
            }
        }
        .font(.caption)
        .foregroundStyle(PeekTheme.muted)
    }

    private func reason(_ reason: CleanSkip.Reason) -> String {
        switch reason {
        case .needsFullDiskAccess: return "It needs Full Disk Access, so CleanPeek left it alone."
        case .notPermitted: return "macOS did not allow it; allow MacPeek when macOS asks."
        case .unavailable: return "The tool that reports it is not installed."
        case .noAnswer: return "macOS did not answer when it was opened, so the scan went on without it."
        case .other: return ""
        }
    }
}

private struct RunLog: View {
    @EnvironmentObject private var store: CleanStore
    @State private var runs: [CleanRun] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(text: "Recent cleans", trailing: runs.isEmpty ? nil : "\(runs.count)")
            if runs.isEmpty {
                Text("No cleans yet.").font(.caption).foregroundStyle(PeekTheme.muted)
            }
            ForEach(runs.prefix(10)) { run in
                VStack(alignment: .leading, spacing: 1) {
                    Text(run.summary).font(.system(size: 12, weight: .medium))
                    Text("\(run.finishedAt, style: .date) \(run.finishedAt, style: .time) · \(run.requestedBy) · \(run.results.count) items")
                        .font(.caption2).foregroundStyle(PeekTheme.muted)
                }
            }
        }
        .peekCard()
        .task(id: store.lastRun?.id) { runs = await store.monitor.runs }
    }
}
#endif
