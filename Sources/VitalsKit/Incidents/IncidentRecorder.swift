import Foundation
import MemoryPeekKit

/// Notes the busiest apps every 20 seconds and, when something goes wrong, keeps what it noted from 10 minutes before to
/// 5 minutes after: memory or swap running out, the CPU flat out, heat, a jump in power draw, an app that crashed, and a
/// restart nobody asked for. Everything stays in its folder on this Mac for 30 days; a console of the Mac's own account
/// reads it on request.
///
/// It has no timer: its host (MacPeek's `VitalsMonitor`, the agent's `HeadlessVitals`) offers it every reading it takes.
public actor IncidentRecorder {
    public struct Sources: Sendable {
        public var processes: @Sendable () async throws -> [IncidentProcess]
        public var reports: CrashReportFolders
        public var bootTime: @Sendable () -> Date?
        /// When macOS was shut down or restarted properly (`ShutdownLog`).
        public var shutdowns: @Sendable () async -> [Date]
        public var physicalMemoryBytes: UInt64?

        public init(processes: @escaping @Sendable () async throws -> [IncidentProcess], reports: CrashReportFolders,
                    bootTime: @escaping @Sendable () -> Date?, shutdowns: @escaping @Sendable () async -> [Date],
                    physicalMemoryBytes: UInt64?) {
            self.processes = processes
            self.reports = reports
            self.bootTime = bootTime
            self.shutdowns = shutdowns
            self.physicalMemoryBytes = physicalMemoryBytes
        }
    }

    public static let sampleSeconds: TimeInterval = 20
    /// How much is kept around an incident.
    public static let before: TimeInterval = 10 * 60
    public static let after: TimeInterval = 5 * 60
    public static let retention: TimeInterval = 30 * 24 * 60 * 60
    public static let maximumIncidents = 200
    static let reportSeconds: TimeInterval = 60
    /// macOS may write the panic report some minutes after the Mac is back.
    static let panicWait: TimeInterval = 15 * 60
    /// Longer without a sample than this and the Mac was asleep: conditions start over.
    static let gap: TimeInterval = 120

    private let sources: Sources
    private var store: IncidentStore
    private var includesReports: Bool
    public private(set) var isOn = false

    private var summaries: [UUID: Incident] = [:]
    private var ring: [IncidentSample] = []
    private var boot: Date?
    private var isSampling = false

    /// Incidents still gaining samples: the spike going on, and whatever happened in the last five minutes.
    private var active: [UUID: Active] = [:]
    private struct Active {
        var incident: Incident
        /// When it stops gaining samples. Nil while the spike goes on.
        var until: Date?
        var kinds: Set<Incident.Kind> = []
        var firstCalm: Date?
        var powerLimit = Double.infinity
        var unsaved = 0
    }

    /// The last time each kind of spike ended, so a Mac that is always busy does not fill the list.
    private var lastEnd: [Incident.Kind: Date] = [:]
    private var knownReports: Set<String> = []
    private var reportsAfter = Date()
    private var lastReportCheck: Date?
    /// The Mac started again after the last recording, which a panic report may still explain.
    private var restart: (last: Date, boot: Date, previousBoot: Date?, samples: [IncidentSample], id: UUID?, until: Date)?

    public init(sources: Sources, folder: URL, includesReports: Bool = true) {
        self.sources = sources
        store = IncidentStore(folder: folder)
        self.includesReports = includesReports
    }

    // MARK: On and off

    public func configure(isOn: Bool, includesReports: Bool, now: Date = Date()) async {
        if includesReports, !self.includesReports { reportsAfter = now }
        self.includesReports = includesReports
        guard isOn != self.isOn else { return }
        if isOn { await start(now: now) } else { stop(now: now) }
    }

    private func start(now: Date) async {
        isOn = true
        for incident in store.loadAll() {
            var incident = incident
            if incident.end == nil {
                // Still going on when MacPeek stopped: it is known to have lasted until the last sample.
                incident.end = max(incident.samples.last?.time ?? incident.start, incident.start)
                incident.describe()
                store.save(incident)
            }
            summaries[incident.id] = incident.summary
        }
        prune(now: now)
        let recent = store.loadRecent()
        boot = sources.bootTime()
        let last = recent.samples.last?.time
        reportsAfter = last.map { max($0, now.addingTimeInterval(-86_400)) } ?? now
        lastReportCheck = nil
        knownReports = []
        ring = recent.samples.filter { now.timeIntervalSince($0.time) <= Self.before && $0.time <= now }
        store.beginRecent(boot: boot, samples: ring)
        guard let last, let boot, boot > last, boot <= now.addingTimeInterval(60) else { return }
        // Nothing recorded before the restart may count towards a spike after it.
        ring = []
        let previous = recent.boot.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
        let samples = recent.samples.filter { last.timeIntervalSince($0.time) <= Self.before }
        restart = (last, boot, previous, samples, nil, now.addingTimeInterval(Self.panicWait))
        var isClean = recent.stopped != nil
        if !isClean {
            let shutdowns = await sources.shutdowns()
            isClean = shutdowns.contains { $0 >= last.addingTimeInterval(-90) && $0 <= boot.addingTimeInterval(60) }
        }
        guard isOn else { return }
        if !isClean { addRestart(report: nil, now: now) }
        checkReports(now: now)
    }

    /// MacPeek quits, the agent stops or the person turns it off. Written down, so the next start knows that nothing
    /// went wrong.
    public func stop(now: Date = Date()) {
        guard isOn else { return }
        isOn = false
        for id in active.keys { finish(id, now: now) }
        active = [:]
        store.appendStop(at: now)
        ring = []
        restart = nil
        lastEnd = [:]
    }

    // MARK: Reading

    /// Newest first, without samples.
    public func incidents(since: Date = .distantPast) -> [Incident] {
        summaries.values.filter { ($0.end ?? .distantFuture) >= since }.sorted { $0.start > $1.start }
    }

    public func incident(_ id: UUID) -> Incident? { active[id]?.incident ?? store.load(id) }

    /// The full crash or panic report of an incident, from macOS's own file. Nil when macOS has removed it.
    public func reportText(_ id: UUID) -> String? {
        guard includesReports, let name = summaries[id]?.report?.fileName else { return nil }
        return sources.reports.text(of: name)
    }

    public func usage() -> (count: Int, bytes: UInt64) { (store.count(), store.bytes()) }

    public func deleteAll() {
        store.deleteAll()
        summaries = [:]
        active = [:]
        restart = nil
    }

    // MARK: Recording

    /// A reading of the whole Mac. At most one every 20 seconds is used; then the processes are read too.
    public func offer(_ sample: VitalsSample) async {
        guard isOn, !isSampling else { return }
        // Half a second of slack: the host's own timer drifts.
        if let last = ring.last?.time, sample.time >= last, sample.time.timeIntervalSince(last) < Self.sampleSeconds - 0.5 { return }
        isSampling = true
        defer { isSampling = false }
        let processes = (try? await sources.processes()) ?? []
        guard isOn else { return }
        record(IncidentSample(sample, apps: IncidentProcess.busiest(processes, keeping: Set(ring.last?.apps.map(\.name) ?? []))))
    }

    func record(_ sample: IncidentSample) {
        let now = sample.time
        if let last = ring.last?.time, now < last || now.timeIntervalSince(last) > Self.gap {
            // The Mac slept, or its clock went back.
            for id in active.keys { finish(id, now: last) }
            active = [:]
            ring = []
        }
        ring.append(sample)
        ring.removeAll { now.timeIntervalSince($0.time) > Self.before }
        store.append(sample, boot: boot, ring: ring)

        for id in active.keys { active[id]?.incident.append(sample) }
        detectSpike(sample)
        if lastReportCheck.map({ now.timeIntervalSince($0) >= Self.reportSeconds }) ?? true { checkReports(now: now) }
        for (id, entry) in active {
            if let until = entry.until, now >= until {
                finish(id, now: now)
                active[id] = nil
            } else if entry.unsaved >= 2 {
                save(id)
            } else {
                active[id]?.unsaved += 1
            }
        }
    }

    // MARK: Spikes

    private func detectSpike(_ sample: IncidentSample) {
        let started = conditions(sample)
        let spike = active.first { $0.value.incident.kind.isSpike }?.key
        guard let id = spike, var entry = active[id] else {
            let fresh = started.filter { kind, _ in
                let wait: TimeInterval = kind == .memory || kind == .heat ? 20 * 60 : 60 * 60
                return lastEnd[kind].map { sample.time.timeIntervalSince($0) >= wait } ?? true
            }
            guard let kind = fresh.keys.max(by: { $0.rank < $1.rank }) else { return }
            let start = fresh[kind] ?? sample.time
            let incident = Incident(kind: kind, start: start, isCritical: isCritical(kind, sample),
                                    physicalMemoryBytes: sources.physicalMemoryBytes, samples: ring)
            active[incident.id] = Active(incident: incident, kinds: Set(fresh.keys), powerLimit: powerLimit() ?? .infinity)
            save(incident.id)
            return
        }
        // One episode: something else that goes wrong while it lasts belongs to it.
        for (kind, start) in started where !entry.kinds.contains(kind) {
            entry.kinds.insert(kind)
            if kind == .power { entry.powerLimit = powerLimit() ?? .infinity }
            if kind.rank > entry.incident.kind.rank { entry.incident.kind = kind }
            entry.incident.start = min(entry.incident.start, start)
        }
        if entry.kinds.contains(where: { isCritical($0, sample) }) { entry.incident.isCritical = true }
        if entry.kinds.contains(where: { holds($0, sample, powerLimit: entry.powerLimit) }) {
            entry.firstCalm = nil
            entry.incident.end = nil
            entry.until = nil
        } else if entry.until == nil {
            let calm = entry.firstCalm ?? sample.time
            entry.firstCalm = calm
            // Over once it has been calm for a minute, from when the calm began.
            if sample.time.timeIntervalSince(calm) >= 60 {
                entry.incident.end = calm
                entry.until = calm.addingTimeInterval(Self.after)
                entry.unsaved = .max - 1
            }
        }
        active[id] = entry
    }

    private func isCritical(_ kind: Incident.Kind, _ sample: IncidentSample) -> Bool { kind == .memory && sample.pressure == .critical }

    /// What is wrong now, and since when.
    private func conditions(_ sample: IncidentSample) -> [Incident.Kind: Date] {
        var result: [Incident.Kind: Date] = [:]
        /// The start of the unbroken stretch up to now in which `test` holds, when it is at least `seconds` long.
        func lasting(_ seconds: TimeInterval, _ test: (IncidentSample) -> Bool) -> Date? {
            guard let first = ring.reversed().prefix(while: test).last, sample.time.timeIntervalSince(first.time) >= seconds else { return nil }
            return first.time
        }
        if sample.pressure == .critical {
            result[.memory] = sample.time
        } else if let since = lasting(Self.before - 30, { $0.pressure == .warning || $0.pressure == .critical }) {
            result[.memory] = since
        }
        if let swap = sample.swapUsedBytes,
           let low = ring.last(where: { ($0.swapUsedBytes ?? .max) <= (ring.compactMap(\.swapUsedBytes).min() ?? 0) }),
           swap >= (low.swapUsedBytes ?? 0) + 2 << 30 {
            result[.swap] = low.time
        }
        if let since = lasting(5 * 60 - 1, { ($0.cpu ?? 0) >= 0.9 }) { result[.cpu] = since }
        if sample.isHot == true { result[.heat] = sample.time }
        if let limit = powerLimit(), let since = lasting(2 * 60 - 1, { ($0.power ?? 0) >= limit }) { result[.power] = since }
        return result
    }

    /// Three times the usual draw of the last ten minutes, and at least 40 W. Nil until there is enough to compare with.
    private func powerLimit() -> Double? {
        guard let now = ring.last?.time else { return nil }
        let earlier = ring.filter { now.timeIntervalSince($0.time) > 2 * 60 }.compactMap(\.power).sorted()
        guard earlier.count >= 9 else { return nil }
        return max(40, earlier[earlier.count / 2] * 3)
    }

    private func holds(_ kind: Incident.Kind, _ sample: IncidentSample, powerLimit: Double) -> Bool {
        switch kind {
        case .memory: return sample.pressure == .warning || sample.pressure == .critical
        case .swap:
            guard let swap = sample.swapUsedBytes,
                  let earlier = ring.first(where: { sample.time.timeIntervalSince($0.time) <= 3 * 60 })?.swapUsedBytes else { return false }
            return swap > earlier + 256 << 20
        case .cpu: return (sample.cpu ?? 0) >= 0.75
        case .heat: return sample.isHot == true
        case .power: return (sample.power ?? 0) >= powerLimit * 0.7
        case .crash, .restart: return false
        }
    }

    // MARK: Crashes and restarts

    private func checkReports(now: Date) {
        lastReportCheck = now
        if let restart, now > restart.until { self.restart = nil }
        guard includesReports else { return }
        for found in sources.reports.new(after: reportsAfter, known: &knownReports) {
            switch found.report.kind {
            case .panic: addRestart(report: found.report, now: now)
            case .crash: addCrash(found, now: now)
            }
        }
    }

    private func addRestart(report: IncidentReport?, now: Date) {
        guard var restart else { return }
        if let id = restart.id {
            // Listed as unexplained already: now it has its reason.
            guard let report, var incident = incident(id) else { return }
            incident.report = report
            keep(incident)
            return
        }
        let incident = Incident(kind: .restart, start: restart.last, end: restart.boot, isCritical: true,
                                physicalMemoryBytes: sources.physicalMemoryBytes, previousBoot: restart.previousBoot,
                                report: report, samples: restart.samples)
        restart.id = incident.id
        self.restart = restart
        active[incident.id] = Active(incident: incident, until: now.addingTimeInterval(Self.after))
        save(incident.id)
    }

    private func addCrash(_ found: FoundReport, now: Date) {
        if let earlier = summaries.values.filter({ $0.kind == .crash && $0.report?.process == found.report.process
            && abs(found.time.timeIntervalSince($0.start)) < 3_600 }).max(by: { $0.start < $1.start }), var incident = incident(earlier.id) {
            incident.count += 1
            keep(incident)
            return
        }
        let samples = ring.filter { $0.time >= found.time.addingTimeInterval(-Self.before) && $0.time <= found.time.addingTimeInterval(Self.after) }
        let incident = Incident(kind: .crash, start: found.time, end: found.time, physicalMemoryBytes: sources.physicalMemoryBytes,
                                report: found.report, samples: samples)
        active[incident.id] = Active(incident: incident, until: found.time.addingTimeInterval(Self.after))
        save(incident.id)
    }

    // MARK: Keeping

    private func save(_ id: UUID) {
        guard var entry = active[id] else { return }
        entry.incident.describe()
        entry.unsaved = 0
        active[id] = entry
        store.save(entry.incident)
        summaries[id] = entry.incident.summary
    }

    /// Saves an incident that changed, whether or not it still gains samples.
    private func keep(_ incident: Incident) {
        if active[incident.id] != nil {
            active[incident.id]?.incident = incident
            return save(incident.id)
        }
        var incident = incident
        incident.describe()
        store.save(incident)
        summaries[incident.id] = incident.summary
    }

    private func finish(_ id: UUID, now: Date) {
        guard var entry = active[id] else { return }
        if entry.incident.end == nil { entry.incident.end = max(entry.firstCalm ?? now, entry.incident.start) }
        for kind in entry.kinds { lastEnd[kind] = entry.incident.end }
        active[id] = entry
        save(id)
        prune(now: now)
    }

    /// Drops what is older than 30 days, and beyond 200 the oldest spikes first: a crash or a restart is rarer.
    private func prune(now: Date) {
        func remove(_ id: UUID) {
            store.delete(id)
            summaries[id] = nil
        }
        for (id, incident) in summaries where now.timeIntervalSince(incident.end ?? incident.start) > Self.retention && active[id] == nil { remove(id) }
        let extra = summaries.count - Self.maximumIncidents
        guard extra > 0 else { return }
        let order = summaries.values.filter { active[$0.id] == nil }
            .sorted { ($0.kind.isSpike ? 0 : 1, $0.start) < ($1.kind.isSpike ? 0 : 1, $1.start) }
        for incident in order.prefix(extra) { remove(incident.id) }
    }
}
