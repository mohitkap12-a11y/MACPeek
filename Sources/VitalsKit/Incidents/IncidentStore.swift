import Foundation

/// The incidents folder, readable only by its owner:
///
/// - `recent.jsonl`: the last minutes of samples, one line every 20 seconds, flushed to the disk each time. It is what
///   is left to read after a crash or a power cut.
/// - `<id>.json`: one incident each.
struct IncidentStore {
    let folder: URL
    private var recent: URL { folder.appendingPathComponent("recent.jsonl") }
    private var lineCount = 0

    /// The recent file is written afresh once it has this many lines (half an hour).
    static let maximumLines = 90

    init(folder: URL) { self.folder = folder }

    /// One line of the recent file: MacPeek started (with the Mac's boot time), a sample, or MacPeek stopped properly.
    struct Line: Codable {
        var boot: Date?
        var sample: IncidentSample?
        var stopped: Date?
    }

    struct Recent {
        var boot: Date?
        var samples: [IncidentSample] = []
        /// Set when the last thing written was a proper stop.
        var stopped: Date?
    }

    func loadRecent() -> Recent {
        var result = Recent()
        guard let data = try? Data(contentsOf: recent) else { return result }
        for part in data.split(separator: UInt8(ascii: "\n")) {
            // A line cut short by the crash is skipped.
            guard let line = try? JSONDecoder.vitals.decode(Line.self, from: Data(part)) else { continue }
            if let boot = line.boot {
                result.boot = boot
                result.stopped = nil
            }
            if let sample = line.sample {
                result.samples.append(sample)
                result.stopped = nil
            }
            if let stopped = line.stopped { result.stopped = stopped }
        }
        return result
    }

    /// Starts the recent file afresh with what is still worth keeping.
    mutating func beginRecent(boot: Date?, samples: [IncidentSample]) {
        let lines = [Line(boot: boot ?? Date(timeIntervalSince1970: 0))] + samples.map { Line(sample: $0) }
        var data = Data()
        for line in lines {
            guard let encoded = try? JSONEncoder.vitals.encode(line) else { continue }
            data.append(encoded)
            data.append(UInt8(ascii: "\n"))
        }
        write(data, to: recent)
        lineCount = lines.count
    }

    mutating func append(_ sample: IncidentSample, boot: Date?, ring: [IncidentSample]) {
        if lineCount >= Self.maximumLines { return beginRecent(boot: boot, samples: ring) }
        append(Line(sample: sample))
    }

    mutating func appendStop(at date: Date) { append(Line(stopped: date)) }

    private mutating func append(_ line: Line) {
        guard var data = try? JSONEncoder.vitals.encode(line) else { return }
        data.append(UInt8(ascii: "\n"))
        guard let handle = try? FileHandle(forWritingTo: recent) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        // To the disk now: a kernel panic loses what is only in memory.
        try? handle.synchronize()
        lineCount += 1
    }

    // MARK: Incidents

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    func save(_ incident: Incident) {
        guard let data = try? JSONEncoder.vitals.encode(incident) else { return }
        write(data, to: file(incident.id))
    }

    func load(_ id: UUID) -> Incident? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder.vitals.decode(Incident.self, from: data)
    }

    func loadAll() -> [Incident] {
        incidentFiles().compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder.vitals.decode(Incident.self, from: $0) }
        }
    }

    func delete(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }

    func deleteAll() { for file in incidentFiles() { try? FileManager.default.removeItem(at: file) } }

    func count() -> Int { incidentFiles().count }

    func bytes() -> UInt64 {
        incidentFiles().reduce(0) { $0 + UInt64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func incidentFiles() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
    }

    private func write(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
