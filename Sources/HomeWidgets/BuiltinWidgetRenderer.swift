import Foundation
import MacPeekCore
import PeekKit
import RemoteAgent
import CPUPeekKit
import MemoryPeekKit
import DiskPeekKit
import NetPeekKit
import GPUPeekKit
import ContainerPeekKit
import ModelPeekKit
import SensorsKit
import VitalsKit
import USBPeekKit
import DNSPeekKit

/// Draws the built-in peeks' Home widgets as cards, the same way third-party peeks do, from the readers MacPeek Remote
/// and MCP use. It keeps the previous CPU ticks and interface counters so it can show rates, and a short trail of
/// recent values for sparklines. Only widgets on screen are rendered, so only they are read.
public actor BuiltinWidgetRenderer {
    private let readers: AgentReaders
    private var previousCores: [CoreTicks]?
    private var traffic = TrafficSampler()
    private var trails: [String: [Double]] = [:]
    private var lastThroughput: (down: Double, up: Double)?
    private let trailLength = 40

    public init(readers: AgentReaders) {
        self.readers = readers
    }

    /// Cards for one built-in widget. Never throws: what could not be read becomes a notice.
    public func render(peek: String, widget: String, size: WidgetSize) async -> [PeekCard] {
        do {
            return try await cards(peek: peek, widget: widget, size: size)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "Not available on this Mac."
            return [.notice(.init(text: message, tone: .neutral))]
        }
    }

    private func remember(_ key: String, _ value: Double) -> [Double] {
        var trail = trails[key] ?? []
        trail.append(value)
        if trail.count > trailLength { trail.removeFirst(trail.count - trailLength) }
        trails[key] = trail
        return trail
    }

    private static func percent(_ fraction: Double) -> String { "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%" }

    private static func tone(_ fraction: Double, warn: Double = 0.75, bad: Double = 0.9) -> PeekTone {
        fraction >= bad ? .bad : (fraction >= warn ? .warn : .accent)
    }

    static func rate(_ bytesPerSecond: Double) -> String { ByteCountText.binary(bytesPerSecond) + "/s" }

    // MARK: Readings

    private func cpuUsage() throws -> (usage: CPUUsage?, snapshot: CPUSnapshot) {
        let snapshot = try readers.cpuSnapshot()
        defer { previousCores = snapshot.cores }
        guard let previous = previousCores else { return (nil, snapshot) }
        return (CoreUsage.between(previous, snapshot.cores), snapshot)
    }

    private func throughput() throws -> (down: Double, up: Double)? {
        if let rates = traffic.ingest(try readers.networkCounters(), at: Date()) {
            lastThroughput = (rates.inBytesPerSecond, rates.outBytesPerSecond)
        }
        return lastThroughput
    }

    // MARK: Widgets

    private func cards(peek: String, widget: String, size: WidgetSize) async throws -> [PeekCard] {
        switch (peek, widget) {
        case ("cpupeek", "usage"):
            let (usage, snapshot) = try cpuUsage()
            let fraction = usage?.total ?? 0
            let trail = usage.map { remember("cpu", $0.total * 100) } ?? trails["cpu"] ?? []
            let load = snapshot.loadAverage.first.map { String(format: "load %.2f", $0) } ?? ""
            let hot = snapshot.thermal?.isElevated == true
            let gauge = PeekCard.gauge(.init(title: "CPU", value: fraction, label: usage == nil ? "–" : Self.percent(fraction),
                                             detail: hot ? "running hot" : load, tone: hot ? .bad : Self.tone(fraction)))
            switch size {
            case .s: return [gauge]
            case .m: return [gauge, .stat(.init(title: "User / System", value: usage.map { "\(Self.percent($0.user)) / \(Self.percent($0.system))" } ?? "–"))]
            default:
                return [gauge, .chart(.init(title: "Last minute", series: [.init(name: "CPU", values: trail)], unit: "%", style: .area, maximum: 100))]
            }
        case ("cpupeek", "top"):
            let snapshot = try await readers.processes()
            let top = snapshot.entries.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(size == .xl ? 8 : 5)
            return [.list(.init(title: "Top CPU", items: top.map { entry in
                .init(id: String(entry.pid), title: entry.name, subtitle: "PID \(entry.pid)", trailing: String(format: "%.1f%%", entry.cpuPercent),
                      tone: entry.cpuPercent > 80 ? .warn : nil, action: "process_quit", actionTitle: "Quit", arguments: ["pid": .number(Double(entry.pid))])
            }))]
        case ("memorypeek", "pressure"):
            let stats = try readers.memory()
            let breakdown = MemoryBreakdown(stats)
            let fraction = breakdown.physical > 0 ? Double(breakdown.used) / Double(breakdown.physical) : 0
            let pressure = stats.pressure ?? .normal
            let tone: PeekTone = pressure == .critical ? .bad : (pressure == .warning ? .warn : .accent)
            let gauge = PeekCard.gauge(.init(title: "Memory", value: fraction, label: Self.percent(fraction),
                                             detail: "\(ByteCountText.memory(breakdown.used)) · \(pressure.rawValue.lowercased())", tone: tone))
            guard size == .l else { return size == .s ? [gauge] : [gauge, .stat(.init(title: "Swap", value: ByteCountText.memory(stats.swapUsedBytes ?? 0)))] }
            return [gauge, .keyValue(.init(pairs: [
                .init(key: "App", value: ByteCountText.memory(breakdown.app)), .init(key: "Wired", value: ByteCountText.memory(breakdown.wired)),
                .init(key: "Compressed", value: ByteCountText.memory(breakdown.compressed)),
                .init(key: "Cached files", value: ByteCountText.memory(breakdown.cachedFiles)), .init(key: "Free", value: ByteCountText.memory(breakdown.free)),
            ]))]
        case ("memorypeek", "top"):
            let snapshot = try await readers.processes()
            let top = snapshot.entries.sorted { $0.residentKB > $1.residentKB }.prefix(size == .xl ? 8 : 5)
            return [.list(.init(title: "Top memory", items: top.map { entry in
                .init(id: String(entry.pid), title: entry.name, subtitle: "PID \(entry.pid)",
                      trailing: ByteCountText.memory(UInt64(entry.residentKB) * 1024), action: "process_quit", actionTitle: "Quit",
                      arguments: ["pid": .number(Double(entry.pid))])
            }))]
        case ("gpupeek", "usage"):
            let snapshot = try await readers.gpu()
            guard let gpu = snapshot.gpus.first, let utilization = gpu.deviceUtilization else {
                return [.gauge(.init(title: "GPU", value: 0, label: "–", detail: "not reported"))]
            }
            let fraction = utilization / 100
            let trail = remember("gpu", utilization)
            let gauge = PeekCard.gauge(.init(title: "GPU", value: fraction, label: Self.percent(fraction), detail: gpu.name, tone: Self.tone(fraction)))
            switch size {
            case .s: return [gauge]
            case .m: return [gauge, .stat(.init(title: "Apps on GPU", value: "\(snapshot.processes.count)"))]
            default: return [gauge, .chart(.init(title: "Recent", series: [.init(name: "GPU", values: trail)], unit: "%", style: .area, maximum: 100))]
            }
        case ("diskpeek", "volumes"):
            let volumes = try readers.volumes()
            guard let root = volumes.first(where: \.isRoot) ?? volumes.first else { return [.notice(.init(text: "No volumes"))] }
            func used(_ volume: VolumeCapacity) -> Double {
                volume.totalBytes > 0 ? 1 - Double(volume.availableForImportantUsageBytes ?? volume.strictlyFreeBytes) / Double(volume.totalBytes) : 0
            }
            let fraction = used(root)
            let available = ByteCountText.storage(root.availableForImportantUsageBytes ?? root.strictlyFreeBytes)
            let gauge = PeekCard.gauge(.init(title: "Disk", value: fraction, label: Self.percent(fraction), detail: "\(available) free",
                                             tone: Self.tone(fraction, warn: 0.85, bad: 0.95)))
            if size == .s { return [gauge] }
            return [.list(.init(title: "Volumes", items: volumes.prefix(size == .l ? 5 : 2).map { volume in
                .init(id: volume.path, title: volume.name, subtitle: ByteCountText.storage(volume.totalBytes),
                      trailing: "\(ByteCountText.storage(volume.availableForImportantUsageBytes ?? volume.strictlyFreeBytes)) free",
                      icon: volume.isRoot ? "internaldrive" : "externaldrive", tone: used(volume) > 0.9 ? .bad : nil, progress: used(volume))
            }))]
        case ("netpeek", "throughput"):
            let rates = try throughput()
            let down = rates?.down ?? 0, up = rates?.up ?? 0
            let downTrail = rates.map { remember("down", $0.down) } ?? trails["down"] ?? []
            let upTrail = rates.map { remember("up", $0.up) } ?? trails["up"] ?? []
            let stats: [PeekCard] = [
                .stat(.init(title: "Download", value: rates == nil ? "–" : Self.rate(down), tone: .accent, icon: "arrow.down")),
                .stat(.init(title: "Upload", value: rates == nil ? "–" : Self.rate(up), icon: "arrow.up")),
            ]
            if size == .m { return stats }
            return stats + [.chart(.init(series: [.init(name: "Down", values: downTrail, tone: .accent), .init(name: "Up", values: upTrail, tone: .good)],
                                         unit: "B/s", style: .line))]
        case ("netpeek", "status"):
            let snapshot = try await readers.networkSnapshot()
            guard let primary = snapshot.primary else { return [.stat(.init(title: "Network", value: "Offline", tone: .bad, icon: "wifi.slash"))] }
            let stat = PeekCard.stat(.init(title: primary.displayName, value: primary.ipv4Addresses.first ?? "No IPv4",
                                           tone: primary.isReachable == false ? .warn : .good, icon: primary.isWiFi ? "wifi" : "cable.connector"))
            if size == .s { return [stat] }
            return [stat, .keyValue(.init(pairs: [.init(key: "Router", value: snapshot.gateway ?? "–"),
                                                  .init(key: "DNS", value: snapshot.dnsServers.prefix(2).joined(separator: ", "))]))]
        case ("portpeek", "listening"):
            let ports = try await readers.ports().sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
            var seen = Set<String>()
            let unique = ports.filter { seen.insert("\($0.port)-\($0.pid)").inserted }
            let limit = size == .m ? 3 : (size == .xl ? 10 : 7)
            return [.list(.init(title: "\(unique.count) listening", items: unique.prefix(limit).map { port in
                .init(id: "\(port.port)-\(port.pid)", title: ":\(port.port)", subtitle: "\(port.processName) · PID \(port.pid)",
                      trailing: port.address == "*" ? "all" : port.address, icon: "network", action: "port_free", actionTitle: "Free",
                      arguments: ["port": .number(Double(port.port))])
            }, emptyText: "Nothing is listening"))]
        case ("processpeek", "top"):
            let snapshot = try await readers.processes()
            let top = snapshot.entries.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(size == .xl ? 10 : 6)
            return [.table(.init(title: "\(snapshot.entries.count) processes", columns: ["Process", "PID", "CPU", "Memory"],
                                 rows: top.map { [$0.name, String($0.pid), String(format: "%.1f%%", $0.cpuPercent), ByteCountText.memory(UInt64($0.residentKB) * 1024)] }))]
        case ("sleeppeek", "status"):
            let snapshot = try await readers.sleep()
            let blocked = snapshot.diagnosis.systemSleepBlocked
            let stat = PeekCard.stat(.init(title: "Sleep", value: blocked ? "Blocked" : "Can sleep", detail: snapshot.diagnosis.headline,
                                           tone: blocked ? .warn : .good, icon: blocked ? "moon.zzz.fill" : "moon.zzz"))
            if size == .s || snapshot.diagnosis.blockers.isEmpty { return [stat] }
            return [stat, .text(.init(text: snapshot.diagnosis.blockers.prefix(2).map(\.assertion.processName).joined(separator: ", "), style: .caption))]
        case ("containerpeek", "running"):
            let snapshot = try await readers.containers()
            let containers = snapshot.allContainers.sorted { ($0.state == .running ? 0 : 1, $0.name) < ($1.state == .running ? 0 : 1, $1.name) }
            return [.list(.init(title: snapshot.summary, items: containers.prefix(size == .m ? 3 : 7).map { container in
                .init(id: container.id, title: container.name, subtitle: container.image, trailing: container.status,
                      icon: "shippingbox", tone: container.state == .running ? .good : nil,
                      action: container.state == .running ? "container_action" : nil, actionTitle: "Stop",
                      arguments: ["container": .string(container.id), "action": "stop"])
            }, emptyText: snapshot.engines.isEmpty ? "No container engine found" : "No containers"))]
        case ("modelpeek", "loaded"):
            let snapshot = try await readers.models()
            let models = snapshot.runners.flatMap { runner in runner.models.map { (runner, $0) } }
            return [.list(.init(title: snapshot.summary, items: models.prefix(size == .m ? 3 : 6).map { runner, model in
                .init(id: "\(runner.kind.rawValue)-\(model.name)", title: model.name, subtitle: runner.kind.displayName,
                      trailing: model.sizeBytes.map(ByteCountText.memory) ?? "", icon: "brain")
            }, emptyText: "No models loaded"))]
        case ("dnspeek", "servers"):
            let configuration = try await readers.dnsConfiguration()
            let servers = configuration.resolvers.flatMap(\.nameservers)
            var unique: [String] = []
            for server in servers where !unique.contains(server) { unique.append(server) }
            if size == .s { return [.stat(.init(title: "DNS", value: unique.first ?? "None", icon: "server.rack"))] }
            return [.list(.init(title: "DNS servers", items: unique.prefix(4).map { .init(id: $0, title: $0, icon: "server.rack") }, emptyText: "None"))]
        case ("usbpeek", "bluetooth"):
            let report = try await readers.bluetooth()
            let devices = report.devices.filter(\.connected)
            return [.list(.init(title: "Bluetooth", items: devices.prefix(size == .l ? 6 : 3).map { device in
                let battery = device.batteryMain ?? [device.batteryLeft, device.batteryRight].compactMap { $0 }.min()
                return .init(id: device.id, title: device.name, subtitle: device.kind, trailing: battery.map { "\($0)%" },
                             icon: "dot.radiowaves.left.and.right", tone: (battery ?? 100) < 20 ? .warn : nil,
                             progress: battery.map { Double($0) / 100 })
            }, emptyText: report.poweredOn == false ? "Bluetooth is off" : "Nothing connected"))]
        case (BuiltinPeeks.systemID, "vitals"):
            var cards: [PeekCard] = []
            for (peekID, widgetID) in [("cpupeek", "usage"), ("memorypeek", "pressure"), ("gpupeek", "usage"), ("diskpeek", "volumes")] {
                if let first = (try? await self.cards(peek: peekID, widget: widgetID, size: .s))?.first { cards.append(first) }
            }
            if size == .xl, let trail = trails["cpu"] {
                cards.append(.chart(.init(title: "CPU", series: [.init(name: "CPU", values: trail)], unit: "%", style: .area, maximum: 100)))
            }
            return cards
        case (BuiltinPeeks.systemID, "sensors"):
            let sensors = try readers.sensors()
            let hottest = sensors.temperatures.max { $0.celsius < $1.celsius }
            let stat = PeekCard.stat(.init(title: "Hottest", value: hottest.map { String(format: "%.0f", $0.celsius) } ?? "–", unit: "°C",
                                           detail: hottest?.name, tone: (hottest?.celsius ?? 0) > 90 ? .bad : ((hottest?.celsius ?? 0) > 75 ? .warn : .accent),
                                           icon: "thermometer.medium"))
            if size == .s { return [stat] }
            var pairs = sensors.fans.map { PeekCard.KeyValue.Pair(key: "Fan \($0.index + 1)", value: "\(Int($0.rpm)) rpm") }
            if let watts = sensors.systemWatts { pairs.append(.init(key: "Power", value: String(format: "%.1f W", watts))) }
            if pairs.isEmpty { pairs.append(.init(key: "Fans", value: "None reported")) }
            if size == .l {
                let top = sensors.temperatures.sorted { $0.celsius > $1.celsius }.prefix(4)
                pairs.append(contentsOf: top.map { .init(key: $0.name, value: String(format: "%.0f °C", $0.celsius)) })
            }
            return [stat, .keyValue(.init(pairs: pairs))]
        case (BuiltinPeeks.systemID, "power"):
            let sensors = try readers.sensors()
            guard let watts = sensors.systemWatts else { return [.stat(.init(title: "Power", value: "–", detail: "Not reported", icon: "bolt"))] }
            let trail = remember("power", watts)
            let stat = PeekCard.stat(.init(title: "Power draw", value: String(format: "%.1f", watts), unit: "W", icon: "bolt.fill"))
            return size == .s ? [stat] : [stat, .chart(.init(series: [.init(name: "W", values: trail)], unit: "W", style: .line))]
        case (BuiltinPeeks.systemID, "alerts"):
            let alerts = (try? await readers.alerts()) ?? []
            return [.list(.init(title: "Alerts", items: alerts.prefix(size == .l ? 6 : 3).map { alert in
                .init(id: alert.id.uuidString, title: alert.title, subtitle: alert.message, trailing: Self.relative(alert.time),
                      icon: alert.kind.symbol, tone: alert.isCritical ? .bad : .warn)
            }, emptyText: "All quiet"))]
        case (BuiltinPeeks.systemID, "history"):
            let points = try await readers.vitalsHistory(Date().addingTimeInterval(-3600), size == .xl ? 120 : 60)
            guard !points.isEmpty else { return [.notice(.init(text: "History is off or still collecting."))] }
            var series: [PeekCard.Chart.Series] = [.init(name: "CPU", values: points.map { ($0.cpu ?? 0) * 100 }, tone: .accent),
                                                   .init(name: "Memory", values: points.map { ($0.memoryUsed ?? 0) * 100 }, tone: .good)]
            if size == .xl { series.append(.init(name: "GPU", values: points.map { ($0.gpu ?? 0) * 100 }, tone: .warn)) }
            return [.chart(.init(title: "Last hour", series: series, unit: "%", style: .line, maximum: 100))]
        case (BuiltinPeeks.systemID, "uptime"):
            let device = readers.device()
            guard let boot = device.bootTime else { return [.stat(.init(title: "Uptime", value: "–", icon: "clock"))] }
            let seconds = Int(Date().timeIntervalSince(boot))
            let text = seconds >= 86_400 ? "\(seconds / 86_400)d \(seconds % 86_400 / 3600)h" : "\(seconds / 3600)h \(seconds % 3600 / 60)m"
            return [.stat(.init(title: "Uptime", value: text, detail: device.displayName, icon: "clock"))]
        default:
            return [.notice(.init(text: "\(peek)/\(widget) is not a built-in widget."))]
        }
    }

    static func relative(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86_400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86_400)d"
    }
}
