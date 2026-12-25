import Foundation
import CPUPeekKit
import MacPeekCore
import VitalsKit

/// Every process on the Mac for incidents. `ps` sees them all, macOS's own such as WindowServer included, but reports
/// resident memory and a decaying CPU average; for the processes this user may inspect, the footprint and the CPU time
/// really used since the last reading replace them (what Activity Monitor shows).
actor IncidentProcessReader {
    private let runner: CommandRunning
    private let usage: ProcessUsageReading
    private var sampler = ProcessCPUSampler()

    init(runner: CommandRunning = ShellCommand(timeout: 10), usage: ProcessUsageReading = SystemProcessUsageReader()) {
        self.runner = runner
        self.usage = usage
    }

    func read(now: Date = Date()) async throws -> [IncidentProcess] {
        let output = try await runner.run("/usr/bin/env", ["LC_ALL=C", "/bin/ps", "-axo", "pid=,%cpu=,rss=,comm="])
        let rows = Self.parse(output.stdout)
        let usages = (try? usage.read())?.usages ?? []
        let percent = Dictionary(sampler.ingest(usages, at: now).map { ($0.pid, $0.percent) }, uniquingKeysWith: { first, _ in first })
        let hasRates = !sampler.isBaselineOnly
        let own = Dictionary(usages.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.map { row in
            var process = row.process
            if let usage = own[row.pid] {
                process.memoryBytes = usage.memoryFootprintBytes
                if hasRates { process.cpuPercent = percent[row.pid] ?? 0 }
            }
            return process
        }
    }

    /// `  412   9.1 1672304 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer`.
    static func parse(_ text: String) -> [(pid: Int, process: IncidentProcess)] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int(parts[0]), let cpu = Double(parts[1]), let resident = UInt64(parts[2]) else { return nil }
            let path = parts[3].trimmingCharacters(in: .whitespaces)
            var name = path.split(separator: "/").last.map(String.init) ?? path
            // A login shell calls itself "-zsh".
            if name.hasPrefix("-") { name.removeFirst() }
            guard !name.isEmpty else { return nil }
            return (pid, IncidentProcess(name: name, path: path.hasPrefix("/") ? path : nil, cpuPercent: cpu, memoryBytes: resident * 1024))
        }
    }
}

public extension IncidentRecorder.Sources {
    static func system() -> IncidentRecorder.Sources {
        let processes = IncidentProcessReader(), device = SystemDeviceInfoReader()
        return IncidentRecorder.Sources(
            processes: { try await processes.read() }, reports: .system(), bootTime: { device.read().bootTime },
            shutdowns: {
                let output = try? await ShellCommand(timeout: 10).run("/usr/bin/env", ["LC_ALL=C", "/usr/bin/last", "-n", "20", "shutdown"])
                return ShutdownLog.parse(output?.stdout ?? "", now: Date())
            },
            physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory)
    }
}
