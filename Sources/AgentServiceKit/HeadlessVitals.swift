import Foundation
import MacPeekCore
import CPUPeekKit
import MemoryPeekKit
import NetPeekKit
import SensorsKit
import VitalsKit

/// The agent's own 24-hour history and alerts, the headless twin of MacPeek's `VitalsMonitor`: every 10 seconds it
/// reads CPU, memory, network and sensors into a `VitalsHistory`, and every 20 seconds it scans processes for the
/// default alert rules. Consoles read both through the usual `vitals.history` and `alerts` operations.
public actor HeadlessVitals {
    public struct Readers: Sendable {
        public var cpu: @Sendable () throws -> CPUSnapshot
        public var memory: @Sendable () throws -> MemoryStats
        public var counters: @Sendable () throws -> [InterfaceCounters]
        public var processes: @Sendable () throws -> ProcessUsageSnapshot
        public var sensors: @Sendable () -> SensorSnapshot?
        /// The startup disk, for the low-space alert. Nil: not read on this tick.
        public var disk: @Sendable () -> DiskObservation? = { nil }

        public init(cpu: @escaping @Sendable () throws -> CPUSnapshot, memory: @escaping @Sendable () throws -> MemoryStats,
                    counters: @escaping @Sendable () throws -> [InterfaceCounters],
                    processes: @escaping @Sendable () throws -> ProcessUsageSnapshot,
                    sensors: @escaping @Sendable () -> SensorSnapshot?) {
            self.cpu = cpu
            self.memory = memory
            self.counters = counters
            self.processes = processes
            self.sensors = sensors
        }
    }

    public static let tickSeconds: TimeInterval = 10
    public static let processScanSeconds: TimeInterval = 20
    public static let saveSeconds: TimeInterval = 5 * 60
    public static let alertLimit = 50

    private let readers: Readers
    private let historyFile: VitalsHistoryFile?
    private let alertsPath: String?
    private let incidents: IncidentRecorder?
    private var recordIncidents: Bool
    private var includesReports: Bool
    private var keepHistory: Bool
    private var raiseAlerts: Bool
    private var history = VitalsHistory()
    private var alerts: [AlertEvent] = []
    private var engine = AlertEngine()
    private var processSampler = ProcessCPUSampler()
    private var traffic = TrafficSampler()
    private var previousCores: [CoreTicks]?
    private var lastProcessScan: Date?
    private var lastSave = Date()
    private var lastPrune = Date.distantPast
    private var task: Task<Void, Never>?

    public init(readers: Readers, historyFile: URL?, alertsFile: URL?, history: Bool, alerts: Bool,
                incidents: IncidentRecorder? = nil, recordIncidents: Bool = false, includesReports: Bool = true) {
        self.incidents = incidents
        self.recordIncidents = recordIncidents && incidents != nil
        self.includesReports = includesReports
        self.readers = readers
        self.historyFile = historyFile.map(VitalsHistoryFile.init(url:))
        alertsPath = alertsFile?.path
        keepHistory = history
        raiseAlerts = alerts
    }

    public func start() async {
        guard task == nil else { return }
        if keepHistory, let historyFile { history = historyFile.load() }
        if let alertsPath, let data = FileManager.default.contents(atPath: alertsPath) {
            alerts = (try? JSONDecoder().decode([AlertEvent].self, from: data)) ?? []
        }
        await incidents?.configure(isOn: recordIncidents, includesReports: includesReports)
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                if let sample = await self?.tick(now: Date()) { await self?.offerIncident(sample) }
                try? await Task.sleep(nanoseconds: UInt64(Self.tickSeconds * 1_000_000_000))
            }
        }
    }

    public func stop() async {
        task?.cancel()
        task = nil
        save()
        await incidents?.stop()
    }

    private func offerIncident(_ sample: VitalsSample) async {
        guard recordIncidents else { return }
        await incidents?.offer(sample)
    }

    public func configure(history: Bool, alerts: Bool, incidents: Bool = false, includesReports: Bool = true) async {
        recordIncidents = incidents && self.incidents != nil
        self.includesReports = includesReports
        await self.incidents?.configure(isOn: recordIncidents, includesReports: includesReports)
        keepHistory = history
        raiseAlerts = alerts
        if !history {
            self.history.clear()
            historyFile?.delete()
        }
        if !alerts { engine = AlertEngine() }
    }

    public func points(since: Date, maximumCount: Int) throws -> [VitalsPoint] {
        guard keepHistory else { throw HeadlessVitalsError.off("History is turned off on this Mac (macpeek-agent set history on).") }
        return history.points(since: since, maximumCount: maximumCount)
    }

    public func recentAlerts() throws -> [AlertEvent] {
        guard raiseAlerts else { throw HeadlessVitalsError.off("Alerts are turned off on this Mac (macpeek-agent set alerts on).") }
        return alerts
    }

    /// One sample. Internal for tests, which drive it with fixed readers and times.
    @discardableResult
    func tick(now: Date) -> VitalsSample? {
        guard keepHistory || raiseAlerts || recordIncidents else { return nil }
        var sample = VitalsSample(time: now)
        if let snapshot = try? readers.cpu() {
            if let previous = previousCores, let usage = CoreUsage.between(previous, snapshot.cores) { sample.cpu = usage.total }
            previousCores = snapshot.cores
            sample.thermal = snapshot.thermal
        }
        if let stats = try? readers.memory() {
            let breakdown = MemoryBreakdown(stats)
            sample.memoryUsed = breakdown.physical > 0 ? Double(breakdown.used) / Double(breakdown.physical) : nil
            sample.pressure = stats.pressure
            sample.swapUsedBytes = stats.swapUsedBytes
        }
        if let counters = try? readers.counters(), let throughput = traffic.ingest(counters, at: now) {
            sample.networkIn = throughput.inBytesPerSecond
            sample.networkOut = throughput.outBytesPerSecond
        }
        if keepHistory || recordIncidents, let sensors = readers.sensors() {
            sample.temperature = sensors.headlineCelsius
            sample.power = sensors.systemWatts
        }
        if keepHistory {
            history.record(sample)
            if now.timeIntervalSince(lastPrune) >= 60 {
                history.prune(now: now)
                lastPrune = now
            }
            if now.timeIntervalSince(lastSave) >= Self.saveSeconds { save(now: now) }
        }
        guard raiseAlerts else { return sample }
        let settings = AlertSettings.default
        var observed: [ProcessObservation]?
        let due = lastProcessScan.map { now.timeIntervalSince($0) >= Self.processScanSeconds - 0.5 } ?? true
        if settings.needsProcesses, due, let snapshot = try? readers.processes() {
            lastProcessScan = now
            let rows = processSampler.ingest(snapshot.usages, at: now)
            let percent = Dictionary(rows.map { ($0.pid, $0.percent) }, uniquingKeysWith: { first, _ in first })
            let own = Int(ProcessInfo.processInfo.processIdentifier)
            observed = snapshot.usages.filter { $0.pid != own }.map {
                ProcessObservation(pid: $0.pid, generation: $0.generation, name: $0.name,
                                   cpuPercent: processSampler.isBaselineOnly ? nil : percent[$0.pid] ?? 0,
                                   footprintBytes: $0.memoryFootprintBytes)
            }
        }
        let observation = AlertObservation(time: now, processes: observed, pressure: sample.pressure, swapUsedBytes: sample.swapUsedBytes,
                                           networkBytesPerSecond: sample.networkIn.map { $0 + (sample.networkOut ?? 0) },
                                           thermal: sample.thermal, disk: readers.disk())
        let events = engine.evaluate(observation, settings: settings)
        guard !events.isEmpty else { return sample }
        alerts = Array((events.reversed() + alerts).prefix(Self.alertLimit))
        if let alertsPath, let data = try? JSONEncoder().encode(alerts) {
            try? writeOwnerOnly(data, to: URL(fileURLWithPath: alertsPath))
        }
        for event in events { print("alert: \(event.title)") }
        return sample
    }

    private func save(now: Date = Date()) {
        lastSave = now
        guard keepHistory, let historyFile else { return }
        try? historyFile.save(history)
    }
}

public enum HeadlessVitalsError: Error, Equatable {
    case off(String)
}
