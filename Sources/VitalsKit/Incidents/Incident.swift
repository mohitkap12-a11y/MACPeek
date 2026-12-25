import Foundation
import MemoryPeekKit
import MacPeekCore

/// What one app was using at one moment of an incident, its helper processes counted with it.
public struct IncidentAppUse: Equatable, Codable, Sendable {
    public var name: String
    /// 100 is one core fully busy.
    public var cpuPercent: Double
    public var memoryBytes: UInt64

    public init(name: String, cpuPercent: Double, memoryBytes: UInt64) {
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }
}

/// The whole Mac and its busiest apps at one moment, taken every 20 seconds. Names and numbers only: never window
/// titles, files, addresses or command lines.
public struct IncidentSample: Equatable, Codable, Sendable {
    public var time: Date
    /// Overall CPU use, 0...1.
    public var cpu: Double?
    public var memoryUsed: Double?
    public var pressure: MemoryPressure?
    public var swapUsedBytes: UInt64?
    public var temperature: Double?
    /// Whole-Mac power draw, watts.
    public var power: Double?
    /// macOS reports the Mac as running hot (thermal state serious or critical).
    public var isHot: Bool?
    public var apps: [IncidentAppUse]

    public init(time: Date, cpu: Double? = nil, memoryUsed: Double? = nil, pressure: MemoryPressure? = nil, swapUsedBytes: UInt64? = nil,
                temperature: Double? = nil, power: Double? = nil, isHot: Bool? = nil, apps: [IncidentAppUse] = []) {
        self.time = time
        self.cpu = cpu
        self.memoryUsed = memoryUsed
        self.pressure = pressure
        self.swapUsedBytes = swapUsedBytes
        self.temperature = temperature
        self.power = power
        self.isHot = isHot
        self.apps = apps
    }

    init(_ sample: VitalsSample, apps: [IncidentAppUse]) {
        self.init(time: sample.time, cpu: sample.cpu, memoryUsed: sample.memoryUsed, pressure: sample.pressure,
                  swapUsedBytes: sample.swapUsedBytes, temperature: sample.temperature, power: sample.power,
                  isHot: sample.thermal.map(\.isElevated), apps: apps)
    }

    public func app(_ name: String) -> IncidentAppUse? { apps.first { $0.name == name } }
}

/// The macOS crash or panic report behind an incident: who, and why. The full text stays in macOS's own file and is
/// read only when somebody opens it.
public struct IncidentReport: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case crash, panic }
    public var kind: Kind
    /// The report's file name in a DiagnosticReports folder.
    public var fileName: String
    /// The process that crashed, or the task that was running at the panic.
    public var process: String?
    /// macOS's own words, shortened.
    public var reason: String
    /// The same in plain words, when the reason is a known one.
    public var plainWords: String?

    public init(kind: Kind, fileName: String, process: String?, reason: String, plainWords: String?) {
        self.kind = kind
        self.fileName = fileName
        self.process = process
        self.reason = reason
        self.plainWords = plainWords
    }
}

/// Something that went wrong on the Mac, with what was running from 10 minutes before to 5 minutes after.
public struct Incident: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case memory, swap, cpu, heat, power, crash, restart

        public var isSpike: Bool { self != .crash && self != .restart }

        /// Which kind names an episode that is several at once: running out of memory also grows swap and heats the Mac.
        var rank: Int {
            switch self {
            case .memory: return 5
            case .heat: return 4
            case .cpu: return 3
            case .swap: return 2
            case .power: return 1
            case .crash, .restart: return 6
            }
        }
    }

    public let id: UUID
    public var kind: Kind
    public var start: Date
    /// Nil while it is still going on. A restart ends when the Mac started again; a crash ends as it starts.
    public var end: Date?
    public var isCritical: Bool
    public var title: String
    /// One line for a list.
    public var detail: String
    /// The first sentence of the explanation ("Xcode took most of it.") and the rest of it.
    public var headline: String
    public var explanation: String
    /// The app the explanation names.
    public var app: String?
    /// How often it happened (an app that crashes again within the hour is counted, not listed again).
    public var count: Int
    public var physicalMemoryBytes: UInt64?
    /// For a restart: when the Mac had started before that.
    public var previousBoot: Date?
    public var report: IncidentReport?
    /// Empty in a list (`incidents.list`).
    public var samples: [IncidentSample]

    public init(id: UUID = UUID(), kind: Kind, start: Date, end: Date? = nil, isCritical: Bool = false, count: Int = 1,
                physicalMemoryBytes: UInt64? = nil, previousBoot: Date? = nil, report: IncidentReport? = nil,
                samples: [IncidentSample] = []) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.isCritical = isCritical
        self.count = count
        self.physicalMemoryBytes = physicalMemoryBytes
        self.previousBoot = previousBoot
        self.report = report
        self.samples = samples
        title = ""
        detail = ""
        headline = ""
        explanation = ""
        describe()
    }

    /// Without its samples, for a list.
    public var summary: Incident {
        var copy = self
        copy.samples = []
        return copy
    }

    /// About an hour of samples: a longer episode keeps every second one from there on, never the first or the last.
    static let maximumSamples = 180

    mutating func append(_ sample: IncidentSample) {
        samples.append(sample)
        guard samples.count > Self.maximumSamples else { return }
        let last = samples.count - 1
        samples = samples.enumerated().filter { $0.offset % 2 == 0 || $0.offset == last }.map(\.element)
    }
}

/// One process as the recorder reads it.
public struct IncidentProcess: Equatable, Sendable {
    public var name: String
    /// How it was started, used only to tell which app it belongs to. Never stored.
    public var path: String?
    public var cpuPercent: Double
    public var memoryBytes: UInt64

    public init(name: String, path: String? = nil, cpuPercent: Double, memoryBytes: UInt64) {
        self.name = name
        self.path = path
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }

    /// The app it counts for: its browser, the app whose bundle it runs from ("Xcode" for the compiler inside Xcode.app),
    /// the app its helper name says, else itself.
    var appName: String {
        if let family = ProcessGrouping.family(of: name), family.isBrowser { return family.name }
        if let part = path?.split(separator: "/").first(where: { $0.hasSuffix(".app") }) { return String(part.dropLast(4)) }
        return ProcessGrouping.family(of: name)?.name ?? name
    }

    static let topByMemory = 8, topByCPU = 6, maximumApps = 20

    /// The busiest apps, largest memory first. `keeping`: apps of the sample before, kept while they run, so an app that
    /// goes missing has really quit.
    static func busiest(_ processes: [IncidentProcess], keeping: Set<String> = []) -> [IncidentAppUse] {
        var totals: [String: IncidentAppUse] = [:]
        for process in processes {
            let name = process.appName
            var use = totals[name] ?? IncidentAppUse(name: name, cpuPercent: 0, memoryBytes: 0)
            use.cpuPercent += process.cpuPercent
            use.memoryBytes += process.memoryBytes
            totals[name] = use
        }
        let byMemory = totals.values.sorted { ($0.memoryBytes, $1.name) > ($1.memoryBytes, $0.name) }
        let byCPU = totals.values.sorted { ($0.cpuPercent, $1.name) > ($1.cpuPercent, $0.name) }
        var names = Set(byMemory.prefix(topByMemory).map(\.name))
        names.formUnion(byCPU.prefix(topByCPU).filter { $0.cpuPercent >= 1 }.map(\.name))
        for app in byMemory where keeping.contains(app.name) && names.count < maximumApps { names.insert(app.name) }
        return byMemory.filter { names.contains($0.name) }.map {
            IncidentAppUse(name: $0.name, cpuPercent: ($0.cpuPercent * 10).rounded() / 10, memoryBytes: $0.memoryBytes)
        }
    }
}
