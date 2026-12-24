#if os(macOS)
import Foundation
import CleanPeekKit

/// Observable state for CleanPeek. The scan itself lives in `SharedCleanMonitor`, shared with MacPeek Remote and the
/// schedule; this store follows it, keeps what the person ticked, and asks it to clean. Nothing scans in the background
/// unless the person opened CleanPeek, asked from MacPeek Remote, or turned the schedule on.
@MainActor
final class CleanStore: ObservableObject {
    @Published private(set) var report = CleanReport()
    @Published var selection: Set<String> = []
    @Published private(set) var isCleaning = false
    @Published private(set) var lastRun: CleanRun?
    @Published private(set) var banner: Banner?
    @Published var expanded: Set<CleanCategory> = []

    let monitor: CleanMonitor
    private var observer: UUID?
    private var selectionScanID: String?
    private var bannerTask: Task<Void, Never>?
    private var isPreview = false

    init(monitor: CleanMonitor = SharedCleanMonitor.monitor) {
        self.monitor = monitor
    }

    /// The screen opened: follow the monitor and scan if there is no recent scan.
    func start() {
        guard observer == nil, !isPreview else { return }
        Task {
            let token = await monitor.addObserver { [weak self] report in
                Task { @MainActor in self?.apply(report) }
            }
            observer = token
            apply(await monitor.report())
        }
    }

    func stop() {
        guard let observer, !isPreview else { return }
        self.observer = nil
        Task { await monitor.removeObserver(observer) }
    }

    func rescan() {
        Task { apply(await monitor.report(refresh: true)) }
    }

    /// The launcher row: what the last scan found, without starting one.
    func summary() async -> String? {
        let report = await monitor.report(startIfNeeded: false)
        guard report.hasScanned else { return nil }
        return report.recommendedBytes > 0 ? "\(CleanBytes.text(report.recommendedBytes)) can go" : "Nothing to clean"
    }

    private func apply(_ report: CleanReport) {
        guard !isPreview else { return }
        self.report = report
        if report.scanID != selectionScanID, !report.isScanning || report.hasScanned {
            // A new scan: start from what is safe. The same scan (a clean removed some items): keep the ticks that remain.
            selectionScanID = report.scanID
            selection = report.defaultSelection
        } else {
            selection = selection.intersection(Set(report.items.filter(\.isRemovable).map(\.id)))
        }
        if lastRun == nil { lastRun = report.lastRun }
    }

    #if DEBUG
    /// Snapshots only: show a report without scanning.
    func preview(_ report: CleanReport, expanded: Set<CleanCategory> = [], run: CleanRun? = nil) {
        isPreview = true
        self.report = report
        selectionScanID = report.scanID
        selection = report.defaultSelection
        self.expanded = expanded
        lastRun = run
        banner = run.map { Banner(kind: .success, text: Self.text(for: $0)) }
    }
    #endif

    var estimate: CleanEstimate { report.estimate(selection) }

    func isSelected(_ item: CleanItem) -> Bool { selection.contains(item.id) }

    func toggle(_ item: CleanItem) {
        guard item.isRemovable else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    /// All of a group's removable items ticked, none, or some.
    func state(of category: CleanCategory) -> Bool? {
        let ids = report.items(in: category).filter(\.isRemovable).map(\.id)
        guard !ids.isEmpty else { return false }
        let ticked = ids.filter(selection.contains).count
        return ticked == 0 ? false : (ticked == ids.count ? true : nil)
    }

    func setCategory(_ category: CleanCategory, _ on: Bool) {
        let ids = report.items(in: category).filter(\.isRemovable).map(\.id)
        if on { selection.formUnion(ids) } else { selection.subtract(ids) }
    }

    func selectRecommended() { selection = report.defaultSelection }
    func selectNone() { selection = [] }

    func clean() {
        guard !isCleaning, !selection.isEmpty else { return }
        isCleaning = true
        let request = CleanRequest(scanID: report.scanID, itemIDs: Array(selection))
        Task {
            do {
                let run = try await monitor.clean(request, requestedBy: "You")
                lastRun = run
                Log.cleanPeek.info("clean: \(run.summary, privacy: .public)")
                show(Banner(kind: run.isComplete ? .success : .error, text: Self.text(for: run)))
            } catch {
                show(Banner(kind: .error, text: error.localizedDescription))
            }
            isCleaning = false
        }
    }

    static func text(for run: CleanRun) -> String {
        var text = run.summary + "."
        if run.trashedBytes > 0 { text += " Empty the Trash to get that space back too." }
        return text
    }

    private func show(_ banner: Banner) {
        self.banner = banner
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { self?.banner = nil }
        }
    }
}
#endif
