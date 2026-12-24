import Foundation

/// Why a clean was refused before anything was removed.
public struct CleanError: Error, Equatable, LocalizedError, Sendable {
    public enum Code: String, Sendable { case scanRunning, staleScan, nothingSelected, cleanRunning }
    public let code: Code
    public let message: String

    public init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// The one place a Mac's scan and cleans go through, shared by CleanPeek's screen, MacPeek Remote and the schedule.
/// A scan runs in the background; asking for the report answers at once with what is known (and the scan's progress).
/// A clean takes item ids from the latest scan only, so nothing is removed that the person did not see.
public actor CleanMonitor {
    /// A finished scan older than this is redone when the report is asked for.
    public static let maximumAge: TimeInterval = 6 * 3600
    /// `refresh` starts a new scan at most this often.
    public static let minimumInterval: TimeInterval = 30

    private let scanner: CleanScanner
    private let executor: CleanExecutor
    private let log: CleanLogStore?
    private let now: @Sendable () -> Date

    private var latest: CleanReport?
    private var partial: CleanReport?
    private var scanTask: Task<CleanReport, Never>?
    private var cleaning = false
    private var history: [CleanRun]
    private var observers: [UUID: @Sendable (CleanReport) -> Void] = [:]

    public init(environment: CleanEnvironment, log: CleanLogStore? = nil) {
        self.scanner = CleanScanner(environment: environment)
        self.executor = CleanExecutor(environment: environment)
        self.log = log
        self.now = environment.now
        self.history = log?.load() ?? []
    }

    /// Calls `observer` whenever the report changes (progress, a finished scan, a clean). Returns a token for `removeObserver`.
    public func addObserver(_ observer: @escaping @Sendable (CleanReport) -> Void) -> UUID {
        let id = UUID()
        observers[id] = observer
        return id
    }

    public func removeObserver(_ id: UUID) { observers[id] = nil }

    /// What is known now. Starts a scan when there is none, the last is older than `maximumAge`, or `refresh` asks
    /// (at most every `minimumInterval`); `startIfNeeded: false` only answers.
    public func report(refresh: Bool = false, startIfNeeded: Bool = true) -> CleanReport {
        if startIfNeeded, scanTask == nil, !cleaning, shouldScan(refresh: refresh) { startScan() }
        return current()
    }

    /// Starts a scan if none is running and waits for it.
    public func scan() async -> CleanReport {
        if scanTask == nil, !cleaning { startScan() }
        if let task = scanTask { return await task.value }
        return current()
    }

    /// Waits for a running scan, if any.
    public func finishScan() async {
        _ = await scanTask?.value
    }

    public func cancelScan() {
        scanTask?.cancel()
    }

    public var summary: CleanSummary? { latest?.summary }
    public var runs: [CleanRun] { history }

    private func shouldScan(refresh: Bool) -> Bool {
        guard let latest, let finished = latest.finishedAt else { return true }
        let age = now().timeIntervalSince(finished)
        if age >= Self.maximumAge { return true }
        return refresh && age >= Self.minimumInterval
    }

    private func startScan() {
        let id = UUID().uuidString
        partial = CleanReport(scanID: id, startedAt: now(), isScanning: true, phase: "Starting", lastRun: history.first)
        notify()
        let scanner = self.scanner
        scanTask = Task {
            let report = await scanner.scan(id: id) { [weak self] update in await self?.progress(update) }
            self.finished(report)
            return report
        }
    }

    private func progress(_ update: CleanScanUpdate) {
        guard var partial else { return }
        partial.phase = update.phase
        partial.items += update.items
        partial.skipped += update.skipped
        partial.notes += update.notes
        self.partial = partial
        notify()
    }

    private func finished(_ report: CleanReport) {
        var report = report
        report.lastRun = history.first
        latest = report
        partial = nil
        scanTask = nil
        notify()
    }

    /// While a scan runs: its groups so far, or the previous scan's items if there was one (so a list never empties).
    private func current() -> CleanReport {
        if let partial {
            guard var shown = latest else { return partial }
            shown.isScanning = true
            shown.phase = partial.phase
            return shown
        }
        return latest ?? CleanReport(lastRun: history.first)
    }

    private func notify() {
        let report = current()
        for observer in observers.values { observer(report) }
    }

    /// Removes the items with these ids from the latest scan. Items it does not know are reported as skipped.
    public func clean(_ request: CleanRequest, requestedBy: String) async throws -> CleanRun {
        guard !cleaning else { throw CleanError(.cleanRunning, "A clean is already running on this Mac.") }
        guard scanTask == nil else { throw CleanError(.scanRunning, "A scan is running. Clean when it finishes.") }
        guard let latest, latest.scanID == request.scanID else {
            throw CleanError(.staleScan, "The list on this Mac changed since it was shown. Scan again and choose again.")
        }
        guard !request.itemIDs.isEmpty else { throw CleanError(.nothingSelected, "Nothing was selected.") }
        let wanted = Set(request.itemIDs)
        let items = latest.items.filter { wanted.contains($0.id) }
        let unknown = request.itemIDs.filter { id in !items.contains { $0.id == id } }
        cleaning = true
        defer { cleaning = false }
        var run = await executor.clean(items, requestedBy: requestedBy)
        if !unknown.isEmpty {
            let skipped = unknown.map { CleanItemResult(itemID: $0, title: $0, category: .other, sizeBytes: 0, outcome: .skipped,
                                                        message: "Not in the latest scan.") }
            run = CleanRun(id: run.id, startedAt: run.startedAt, finishedAt: run.finishedAt, requestedBy: run.requestedBy,
                           results: run.results + skipped, availableBefore: run.availableBefore, availableAfter: run.availableAfter)
        }
        record(run)
        return run
    }

    /// Cleans the items a schedule may remove (`CleanSchedule.eligible`) after a fresh scan. Nil when there were none.
    public func cleanScheduled(requestedBy: String = "Schedule") async -> CleanRun? {
        let report = await scan()
        let ids = report.items.filter(CleanSchedule.eligible).map(\.id)
        guard !ids.isEmpty else { return nil }
        return try? await clean(CleanRequest(scanID: report.scanID, itemIDs: ids), requestedBy: requestedBy)
    }

    private func record(_ run: CleanRun) {
        history.insert(run, at: 0)
        history = Array(history.prefix(CleanLogStore.limit))
        log?.append(run)
        if var latest {
            // A partly removed item stays listed, so what is left can be cleaned again once its cause is fixed.
            let removed = Set(run.results.filter { $0.outcome == .deleted || $0.outcome == .trashed }.map(\.itemID))
            latest.items.removeAll { removed.contains($0.id) }
            let partly = Dictionary(run.results.filter { $0.outcome == .partial }.map { ($0.itemID, $0.sizeBytes) }, uniquingKeysWith: { a, _ in a })
            latest.items = latest.items.map { item in
                guard let freed = partly[item.id] else { return item }
                let left = item.sizeBytes > freed ? item.sizeBytes - freed : 0
                if left > 0 { return item.resized(to: left, blocked: item.blocked) }
                // All that could go went: only the blocked part is left.
                return item.blocked.map { item.whollyBlocked($0.reason, bytes: $0.bytes) } ?? item
            }
            latest.lastRun = run
            if let after = run.availableAfter, let volume = latest.volume {
                latest.volume = CleanVolume(name: volume.name, totalBytes: volume.totalBytes, availableBytes: after,
                                            availableForImportantBytes: volume.importantUsageBytes.map { max($0, after) })
            }
            // The ids stay valid for what is left, so the person can clean more from the same list.
            self.latest = latest
        }
        notify()
    }
}

/// One monitor per process, so CleanPeek's screen, MacPeek Remote and the schedule share one scan and one log. The log
/// lives in the person's own Application Support folder (the agent runs as that person too).
public enum SharedCleanMonitor {
    public static let logDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MacPeek", isDirectory: true)

    public static let monitor = CleanMonitor(environment: .system(), log: CleanLogStore(directory: logDirectory))
}

/// The startup disk for the low-space alert: read at most once a minute, with what CleanPeek's last scan found can go.
public final class StartupDiskReading: @unchecked Sendable {
    public struct Reading: Equatable, Sendable {
        public let name: String
        /// Free, counting what macOS frees by itself.
        public let availableBytes: UInt64
        public let reclaimableBytes: UInt64?
    }

    private let lock = NSLock()
    private var last: (time: Date, reading: Reading?)?
    private let interval: TimeInterval
    private let volume: @Sendable () -> CleanVolume?
    private let monitor: CleanMonitor?
    private var reclaimable: UInt64?

    public init(interval: TimeInterval = 60, monitor: CleanMonitor? = SharedCleanMonitor.monitor,
                volume: @escaping @Sendable () -> CleanVolume? = { CleanVolumeReader.read(path: "/") }) {
        self.interval = interval
        self.monitor = monitor
        self.volume = volume
    }

    public func read(now: Date = Date()) -> Reading? {
        lock.lock()
        defer { lock.unlock() }
        if let last, now.timeIntervalSince(last.time) < interval { return last.reading }
        if let monitor {
            Task { [weak self] in
                let value = await monitor.summary?.recommendedBytes
                self?.setReclaimable(value)
            }
        }
        let reading = volume().map {
            Reading(name: $0.name, availableBytes: $0.importantUsageBytes ?? $0.availableBytes, reclaimableBytes: reclaimable)
        }
        last = (now, reading)
        return reading
    }

    private func setReclaimable(_ value: UInt64?) {
        lock.lock()
        reclaimable = value
        lock.unlock()
    }
}
