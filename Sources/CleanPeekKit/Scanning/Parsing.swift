import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// `xcrun simctl` JSON.
public enum SimulatorParsing {
    public struct Device: Equatable, Sendable { public let udid: String; public let name: String; public let reason: String? }
    public struct Runtime: Equatable, Sendable {
        public let identifier: String
        /// e.g. `com.apple.CoreSimulator.SimRuntime.iOS-17-0`, what devices name.
        public let runtimeIdentifier: String
        public let platform: String
        public let version: String
        public let sizeBytes: UInt64
        public let deletable: Bool
        public let lastUsed: Date?
    }

    /// Devices `simctl list devices -j` marks unavailable.
    public static func unavailableDevices(_ json: String) -> [Device] {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = root["devices"] as? [String: [[String: Any]]] else { return [] }
        return devices.values.flatMap { $0 }.compactMap { device in
            guard (device["isAvailable"] as? Bool) == false, let udid = device["udid"] as? String, isUDID(udid) else { return nil }
            return Device(udid: udid, name: device["name"] as? String ?? "Simulator", reason: device["availabilityError"] as? String)
        }.sorted { $0.name < $1.name }
    }

    /// Runtimes that have at least one simulator Xcode can run.
    public static func runtimesInUse(_ json: String) -> Set<String> {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = root["devices"] as? [String: [[String: Any]]] else { return [] }
        return Set(devices.filter { $0.value.contains { ($0["isAvailable"] as? Bool) == true } }.keys)
    }

    /// `simctl runtime list -j`: an object keyed by identifier.
    public static func runtimes(_ json: String) -> [Runtime] {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [] }
        let dates = ISO8601DateFormatter()
        return root.values.compactMap { value in
            guard let identifier = value["identifier"] as? String, isUDID(identifier) else { return nil }
            let platformID = (value["platformIdentifier"] as? String) ?? ""
            let platform = platformID.contains("iphone") ? "iOS" : platformID.contains("watch") ? "watchOS"
                : platformID.contains("appletv") ? "tvOS" : platformID.contains("xr") ? "visionOS" : "Simulator"
            return Runtime(identifier: identifier, runtimeIdentifier: value["runtimeIdentifier"] as? String ?? "", platform: platform, version: value["version"] as? String ?? "",
                           sizeBytes: (value["sizeBytes"] as? NSNumber)?.uint64Value ?? 0,
                           deletable: value["deletable"] as? Bool ?? false,
                           lastUsed: (value["lastUsedAt"] as? String).flatMap { dates.date(from: $0) })
        }.sorted { ($0.platform, $0.version) < ($1.platform, $1.version) }
    }

    /// Simulator device and runtime ids are UUIDs; nothing else is ever passed to simctl.
    public static func isUDID(_ value: String) -> Bool { UUID(uuidString: value) != nil }
}

/// `docker system df --format '{{json .}}'`: one JSON object per line with sizes like "1.2GB".
public enum DockerParsing {
    public static func diskUsage(_ output: String) -> (total: UInt64, reclaimable: UInt64) {
        var total: UInt64 = 0, reclaimable: UInt64 = 0
        for line in output.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            total += bytes(row["Size"] as? String ?? "")
            // "1.2GB (40%)"
            let text = (row["Reclaimable"] as? String ?? "").split(separator: " ").first.map(String.init) ?? ""
            reclaimable += bytes(text)
        }
        return (total, reclaimable)
    }

    /// "1.234GB", "500MB", "12kB", "0B" (Docker uses decimal units).
    public static func bytes(_ text: String) -> UInt64 {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1)]
        for (suffix, factor) in units where trimmed.hasSuffix(suffix) {
            guard let value = Double(trimmed.dropLast(suffix.count)) else { return 0 }
            return UInt64(value * factor)
        }
        return 0
    }
}

/// Identical files: same size, then the same first and last 64 KB, then the same SHA-256 of the whole file.
public enum DuplicateFinder {
    /// Hashing stops after this much, so a scan of a huge video library stays bounded.
    static let hashBudget: UInt64 = 40_000_000_000

    static func items(candidates: [HomeWalk.File], home: String) -> [CleanItem] {
        var budget = hashBudget
        var items: [CleanItem] = []
        let bySize = Dictionary(grouping: candidates.filter { $0.logicalBytes > 0 }, by: \.logicalBytes).filter { $0.value.count > 1 }
        for (_, files) in bySize.sorted(by: { $0.key > $1.key }) {
            if Task.isCancelled { break }
            let byEnds = Dictionary(grouping: files) { endsHash($0.path) ?? UUID().uuidString }.values.filter { $0.count > 1 }
            for group in byEnds {
                let cost = group.reduce(UInt64(0)) { $0 + $1.logicalBytes }
                guard cost <= budget else { continue }
                budget -= cost
                let byContent = Dictionary(grouping: group) { fullHash($0.path) ?? UUID().uuidString }.values.filter { $0.count > 1 }
                for set in byContent {
                    let kept = keeper(set, home: home)
                    let keptDisplay = CleanPaths.display(kept.path, home: home)
                    for copy in set where copy.path != kept.path {
                        items.append(CleanItem(category: .duplicates, rule: "file.duplicate", title: (copy.path as NSString).lastPathComponent,
                                               detail: "In \(CleanPaths.display((copy.path as NSString).deletingLastPathComponent, home: home)). Same content as \(keptDisplay), which is kept.",
                                               path: copy.path, sizeBytes: copy.bytes, fileCount: 1, modified: copy.modified,
                                               safety: .personal, method: .trash, group: kept.path))
                    }
                }
            }
        }
        return Array(items.sorted { $0.sizeBytes > $1.sizeBytes }.prefix(300))
    }

    /// The copy to keep: not in Downloads or on the Desktop if another one is elsewhere, then the shortest path, then the
    /// newest.
    static func keeper(_ files: [HomeWalk.File], home: String) -> HomeWalk.File {
        func transient(_ file: HomeWalk.File) -> Bool {
            file.path.hasPrefix(home + "/Downloads/") || file.path.hasPrefix(home + "/Desktop/")
        }
        return files.sorted { a, b in
            if transient(a) != transient(b) { return !transient(a) }
            if a.path.count != b.path.count { return a.path.count < b.path.count }
            return (a.modified ?? .distantPast) > (b.modified ?? .distantPast)
        }[0]
    }

    static func endsHash(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let chunk = 65_536
        var hasher = SHA256()
        guard let head = try? handle.read(upToCount: chunk) else { return nil }
        hasher.update(data: head)
        if let end = try? handle.seekToEnd(), end > UInt64(chunk * 2) {
            try? handle.seek(toOffset: end - UInt64(chunk))
            if let tail = try? handle.read(upToCount: chunk) { hasher.update(data: tail) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullHash(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            if Task.isCancelled { return nil }
            // nil at the end of the file; a read error throws.
            let read: Data?
            do { read = try handle.read(upToCount: 4 << 20) } catch { return nil }
            guard let data = read, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
