import Foundation
import MacPeekCore
import MemoryPeekKit

// The words of an incident: its title, the line in a list and the explanation. Worked out from what was recorded, and
// without clock times: the console that shows them may be in another time zone.
extension Incident {
    mutating func describe() {
        app = nil
        switch kind {
        case .memory: describeMemory()
        case .swap: describeSwap()
        case .cpu: describeCPU()
        case .heat: describeHeat()
        case .power: describePower()
        case .crash: describeCrash()
        case .restart: describeRestart()
        }
    }

    // MARK: Spikes

    private mutating func describeMemory() {
        title = isCritical ? "Memory ran out" : "Memory was tight"
        guard let growth = biggestGrowth() else {
            detail = "Memory pressure was high" + (lasted.map { " for \($0)" } ?? "")
            headline = detail + "."
            explanation = ""
            return
        }
        app = growth.name
        var rest: [String] = []
        if growth.bytes >= 1 << 30 {
            headline = "\(growth.name) took most of it."
            detail = "\(growth.name) grew from \(ByteCountText.memory(growth.low)) to \(ByteCountText.memory(growth.high)) in \(IncidentText.duration(growth.seconds))"
            rest.append("It grew by \(ByteCountText.memory(growth.bytes)) in \(IncidentText.duration(growth.seconds)).")
        } else {
            headline = "\(growth.name) was using the most."
            detail = "\(growth.name) was using the most, \(ByteCountText.memory(growth.high))"
            rest.append("It held \(ByteCountText.memory(growth.high)), and no app grew by much.")
        }
        if swapGrowth >= 512 << 20 { rest.append("The Mac moved \(ByteCountText.memory(swapGrowth)) to swap.") }
        if let recovery = recovery(of: growth.name, high: growth.high) { rest.append(recovery) }
        explanation = rest.joined(separator: " ")
    }

    private mutating func describeSwap() {
        title = "Swap grew quickly"
        detail = "Grew by \(ByteCountText.memory(swapGrowth))"
        headline = "Swap grew by \(ByteCountText.memory(swapGrowth))."
        explanation = "The Mac was moving memory to the disk to make room."
        guard let growth = biggestGrowth() else { return }
        app = growth.name
        if growth.bytes >= 512 << 20 {
            detail += ". \(growth.name) grew the most, by \(ByteCountText.memory(growth.bytes))"
            explanation += " \(growth.name) grew the most, by \(ByteCountText.memory(growth.bytes)) in \(IncidentText.duration(growth.seconds))."
        } else {
            detail += ". \(growth.name) was using the most memory"
            explanation += " \(growth.name) was using the most memory, \(ByteCountText.memory(growth.high))."
        }
    }

    private mutating func describeCPU() {
        title = "CPU was flat out"
        let time = lasted.map { " for \($0)" } ?? ""
        guard let busy = busiest() else {
            detail = "Above 90%" + time
            headline = "The CPU was above 90%\(time)."
            explanation = ""
            return
        }
        app = busy.name
        detail = "\(busy.name) used \(IncidentText.percent(busy.percent)) on average" + time
        headline = "\(busy.name) was the busiest."
        explanation = "It used \(IncidentText.percent(busy.percent)) CPU on average, where 100% is one core. The whole Mac was near its limit\(time)."
    }

    private mutating func describeHeat() {
        title = "The Mac ran hot"
        let hottest = during.compactMap(\.temperature).max()
        let reached = hottest.map { "Reached \(Int($0.rounded())) °C" } ?? "macOS slowed the Mac to cool it"
        let busy = busiest()
        app = busy?.name
        detail = reached + (busy.map { ". \($0.name) was the busiest app" } ?? "")
        headline = busy.map { "\($0.name) was the busiest." } ?? reached + "."
        explanation = (busy.map { "It used \(IncidentText.percent($0.percent)) CPU on average. " } ?? "")
            + (hottest.map { "The chip reached \(Int($0.rounded())) °C, and macOS slowed it down to cool it." } ?? "macOS slowed the chip down to cool it.")
    }

    private mutating func describePower() {
        title = "High power draw"
        let values = during.compactMap(\.power)
        let watts = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        let before = samples.filter { $0.time < start }.compactMap(\.power)
        let time = lasted.map { " for \($0)" } ?? ""
        let busy = busiest()
        app = busy?.name
        let draw = watts.map { "\(Int($0.rounded())) W" } ?? "Well above normal"
        detail = draw + time + (busy.map { ". \($0.name) was the busiest app" } ?? "")
        headline = busy.map { "\($0.name) was the busiest app." } ?? "The Mac drew \(draw)."
        explanation = "The Mac drew \(draw) on average\(time)"
        if !before.isEmpty { explanation += ", up from \(Int((before.reduce(0, +) / Double(before.count)).rounded())) W before" }
        explanation += ". macOS reports power for the whole Mac only, so this is the busiest app, not a measured share."
    }

    // MARK: Crashes and restarts

    private mutating func describeCrash() {
        let name = report?.process ?? "An app"
        app = report?.process
        title = "\(name) crashed"
        let why = report?.plainWords ?? report?.reason ?? "macOS gave no reason"
        detail = why + (count > 1 ? ". \(count) times within an hour" : "")
        headline = IncidentText.sentence(why)
        var state: [String] = []
        if let last = samples.last(where: { $0.time <= start }) {
            if let cpu = last.cpu { state.append("CPU was at \(Int((cpu * 100).rounded()))%") }
            if let pressure = last.pressure { state.append("memory pressure was \(IncidentText.word(pressure))") }
        }
        explanation = (count > 1 ? "It crashed \(count) times within an hour. " : "")
            + (state.isEmpty ? "" : IncidentText.sentence("Just before, " + state.joined(separator: " and ")))
    }

    private mutating func describeRestart() {
        let isPanic = report?.kind == .panic
        title = isPanic ? "Restarted after a kernel panic" : "Stopped without shutting down"
        let last = samples.last { $0.time <= start }
        let busy = last?.apps.filter { $0.name != "kernel_task" }.max { $0.cpuPercent < $1.cpuPercent }
        var parts: [String] = []
        let away = end.map { $0.timeIntervalSince(start) } ?? 0
        // The Mac may have slept before it went down, so a long gap is not called downtime.
        parts.append(away <= 3_600 ? "Down for \(IncidentText.duration(away))" : "Nothing recorded for \(IncidentText.duration(away)) before it started again")
        if let busy, busy.cpuPercent >= 50 {
            app = busy.name
            parts.append("\(busy.name) was at \(IncidentText.percent(busy.cpuPercent)) CPU just before")
        }
        detail = parts.joined(separator: ". ")
        if isPanic {
            headline = IncidentText.sentence(report?.plainWords ?? "macOS hit a problem it could not recover from and restarted")
            explanation = ""
        } else {
            headline = "The Mac lost power or was forced off."
            explanation = "macOS left no panic report, so it can't be told apart from a held power button, a flat battery or a power cut."
        }
    }

    // MARK: Figures

    /// The samples while it lasted: the one at the end is already calm.
    private var during: [IncidentSample] { samples.filter { $0.time >= start && ($0.time < (end ?? .distantFuture) || $0.time == start) } }

    private var lasted: String? { end.map { IncidentText.duration($0.timeIntervalSince(start)) } }

    private var swapGrowth: UInt64 {
        let values = samples.filter { $0.time <= (end ?? .distantFuture) }.compactMap(\.swapUsedBytes)
        guard let low = values.first, let high = values.max() else { return 0 }
        return high > low ? high - low : 0
    }

    private struct Growth {
        var name: String
        var low: UInt64
        var high: UInt64
        /// How long the climb took: from the last time it was near its low to the first time near its high.
        var seconds: TimeInterval
        var bytes: UInt64 { high - low }
    }

    /// The app whose memory rose the most up to the end, or the largest one when none rose by a gigabyte.
    private func biggestGrowth() -> Growth? {
        let window = samples.filter { $0.time <= (end ?? .distantFuture) }
        var best: Growth?, largest: Growth?
        for name in Set(window.flatMap { $0.apps.map(\.name) }) {
            let uses = window.map { (time: $0.time, bytes: $0.app(name)?.memoryBytes ?? 0) }
            guard let high = uses.max(by: { $0.bytes < $1.bytes }), let top = uses.firstIndex(where: { $0.bytes == high.bytes }) else { continue }
            let low = uses[...top].map(\.bytes).min() ?? 0
            let rise = Double(high.bytes - low)
            let from = uses[...top].last { Double($0.bytes) <= Double(low) + rise * 0.05 }?.time ?? high.time
            let to = uses.first { $0.time >= from && Double($0.bytes) >= Double(low) + rise * 0.95 }?.time ?? high.time
            let growth = Growth(name: name, low: low, high: high.bytes, seconds: max(to.timeIntervalSince(from), 20))
            if (growth.bytes, name) > (best?.bytes ?? 0, best?.name ?? "") { best = growth }
            if (growth.high, name) > (largest?.high ?? 0, largest?.name ?? "") { largest = growth }
        }
        if let best, best.bytes >= 1 << 30 { return best }
        return largest
    }

    /// The app with the highest average CPU use from start to end.
    private func busiest() -> (name: String, percent: Double)? {
        let window = during
        guard !window.isEmpty else { return nil }
        var totals: [String: Double] = [:]
        // kernel_task is how macOS cools the Mac (it takes the cores away), never the cause.
        for app in window.flatMap(\.apps) where app.name != "kernel_task" { totals[app.name, default: 0] += app.cpuPercent }
        guard let top = totals.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), top.value > 0 else { return nil }
        return (top.key, top.value / Double(window.count))
    }

    private func recovery(of name: String, high: UInt64) -> String? {
        guard let end, let after = samples.first(where: { $0.time >= end }) else { return nil }
        guard let use = after.app(name) else { return "It recovered when \(name) quit." }
        return use.memoryBytes < high / 2 ? "It recovered when \(name) let the memory go." : nil
    }
}

enum IncidentText {
    /// "40 seconds", "9 minutes", "1 hour 5 minutes", "3 days".
    static func duration(_ seconds: TimeInterval) -> String {
        func unit(_ count: Int, _ name: String) -> String { "\(count) \(name)\(count == 1 ? "" : "s")" }
        let total = Int(max(seconds, 1).rounded())
        if total < 60 { return unit(total, "second") }
        let minutes = Int((Double(total) / 60).rounded())
        if minutes < 60 { return unit(minutes, "minute") }
        if minutes < 48 * 60 { return unit(minutes / 60, "hour") + (minutes % 60 == 0 ? "" : " " + unit(minutes % 60, "minute")) }
        return unit(minutes / 1_440, "day")
    }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    static func word(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: return "normal"
        case .warning: return "high"
        case .critical: return "critical"
        }
    }

    static func sentence(_ text: String) -> String {
        guard let first = text.first else { return "" }
        return first.uppercased() + text.dropFirst() + (text.hasSuffix(".") ? "" : ".")
    }
}
