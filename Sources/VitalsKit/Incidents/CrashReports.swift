import Foundation

/// A crash or kernel panic macOS wrote a report about.
public struct FoundReport: Equatable, Sendable {
    public var time: Date
    public var report: IncidentReport

    public init(time: Date, report: IncidentReport) {
        self.time = time
        self.report = report
    }
}

/// Reads macOS's own reports: `.ips` (a JSON line, then a JSON body), and the older `.crash` and `.panic` text files.
/// Everything in them is treated as data: only the names and reasons below are taken.
public enum CrashReportParser {
    /// Nil for the other reports in the same folder (hangs, spins, energy use) and for files it can't read.
    public static func parse(_ data: Data, fileName: String, modified: Date) -> FoundReport? {
        let text = String(decoding: data, as: UTF8.self)
        guard fileName.hasSuffix(".ips") else { return parseText(text, fileName: fileName, modified: modified) }
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = lines.first, let header = object(first) else { return nil }
        let body = lines.count > 1 ? object(lines[1]) ?? [:] : [:]
        let type = (header["bug_type"] as? String) ?? (header["bug_type"] as? Int).map(String.init) ?? ""
        let time = date(body["captureTime"]) ?? date(header["timestamp"]) ?? modified
        switch type {
        case "309": return crash(header, body, fileName: fileName, time: time)
        case "210":
            guard let string = body["panicString"] as? String ?? header["panicString"] as? String else { return nil }
            return panic(string, fileName: fileName, time: modified)
        default: return nil
        }
    }

    private static func object<S: StringProtocol>(_ text: S) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func crash(_ header: [String: Any], _ body: [String: Any], fileName: String, time: Date) -> FoundReport {
        let process = clean(header["app_name"] as? String ?? body["procName"] as? String ?? header["name"] as? String, limit: 80)
        let exception = body["exception"] as? [String: Any]
        let termination = body["termination"] as? [String: Any]
        let type = exception?["type"] as? String, signal = exception?["signal"] as? String
        let indicator = clean(termination?["indicator"] as? String, limit: 120)
        var reason = [type, signal.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        if let indicator { reason += (reason.isEmpty ? "" : ": ") + indicator }
        let space = termination?["namespace"] as? String
        return FoundReport(time: time, report: IncidentReport(
            kind: .crash, fileName: fileName, process: process, reason: clean(reason, limit: 300) ?? "No reason given",
            plainWords: crashWords(type: type ?? "", signal: signal ?? "", namespace: space ?? "")))
    }

    static func crashWords(type: String, signal: String, namespace: String) -> String? {
        switch namespace {
        case "CODESIGNING": return "macOS stopped it because its code signature is not valid"
        case "DYLD": return "It could not start: a library it needs is missing or does not fit"
        case "JETSAM": return "macOS stopped it to free memory"
        case "TCC": return "macOS stopped it for using something it did not ask permission for"
        default: break
        }
        if type == "EXC_BAD_ACCESS" || signal == "SIGSEGV" || signal == "SIGBUS" { return "It used memory it should not have, a bug in the app" }
        if type == "EXC_BREAKPOINT" || signal == "SIGTRAP" { return "It stopped itself when one of its own checks failed" }
        if signal == "SIGABRT" { return "It stopped itself after an error it could not handle" }
        if type == "EXC_BAD_INSTRUCTION" || signal == "SIGILL" { return "It ran an instruction this Mac can't run, or hit one of its own checks" }
        if type == "EXC_RESOURCE" { return "macOS stopped it for using too much CPU or memory" }
        if signal == "SIGKILL" { return "macOS stopped it" }
        return nil
    }

    private static func parseText(_ text: String, fileName: String, modified: Date) -> FoundReport? {
        if fileName.hasSuffix(".panic") { return panic(text, fileName: fileName, time: modified) }
        guard fileName.hasSuffix(".crash") else { return nil }
        func field(_ name: String) -> String? {
            text.split(separator: "\n").first { $0.hasPrefix(name + ":") }
                .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
        }
        guard let process = field("Process") else { return nil }
        let exception = field("Exception Type") ?? ""
        let parts = exception.split(separator: " ", maxSplits: 1).map(String.init)
        let name = process.range(of: " [").map { String(process[..<$0.lowerBound]) } ?? process
        return FoundReport(time: date(field("Date/Time")) ?? modified, report: IncidentReport(
            kind: .crash, fileName: fileName, process: clean(name, limit: 80), reason: clean(exception, limit: 300) ?? "No reason given",
            plainWords: crashWords(type: parts.first ?? "", signal: parts.count > 1 ? parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "()")) : "",
                                   namespace: "")))
    }

    // MARK: Panics

    /// `panic(cpu 4 caller 0xfffffe00…): userspace watchdog timeout: … @file.c:12` and, further down,
    /// `Panicked task 0x…: 3456 pages, 4 threads: pid 123: watchdogd`.
    static func panic(_ text: String, fileName: String, time: Date) -> FoundReport? {
        let lines = text.replacingOccurrences(of: "\\n", with: "\n").split(separator: "\n").map(String.init)
        guard let line = lines.first(where: { $0.contains("panic(") }) else { return nil }
        var reason = line
        if let close = line.range(of: "): ") { reason = String(line[close.upperBound...]) }
        if let source = reason.range(of: " @", options: .backwards), reason[source.upperBound...].contains(":") { reason = String(reason[..<source.lowerBound]) }
        reason = reason.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        let task = lines.first { $0.hasPrefix("Panicked task") || $0.hasPrefix("Process name corresponding to current thread") }
            .flatMap { $0.components(separatedBy: ": ").last }
        return FoundReport(time: time, report: IncidentReport(kind: .panic, fileName: fileName, process: clean(task, limit: 80),
                                                              reason: clean(reason, limit: 400) ?? "No reason given", plainWords: panicWords(reason)))
    }

    static func panicWords(_ reason: String) -> String? {
        let text = reason.lowercased()
        if text.contains("watchdog timeout") {
            let seconds = text.range(of: #"in (\d+) seconds"#, options: .regularExpression)
                .flatMap { Int(text[$0].filter(\.isNumber)) }.map { " for \(IncidentText.duration(TimeInterval($0)))" } ?? ""
            if text.contains("windowserver") { return "The part of macOS that draws the screen stopped answering\(seconds), so macOS restarted the Mac" }
            return "macOS stopped answering\(seconds), so it restarted the Mac"
        }
        if text.contains("sleep transition") || text.contains("sleep/wake") || text.contains("wake transition") {
            return "The Mac got stuck going to sleep or waking up. Often a driver or a connected device"
        }
        if text.contains("zone_map_exhausted") || text.contains("zalloc") { return "The core of macOS ran out of memory of its own" }
        if text.contains("nvme") || text.contains("ans2") || text.contains("apfs") { return "The built-in storage, or the file system on it, stopped answering as it should" }
        if text.contains("gpu") || text.contains("agx") { return "The graphics chip or its driver stopped working" }
        if text.contains("kernel trap") || text.contains("kernel data abort") || text.contains("unexpected kernel") || text.contains("page fault") {
            return "The core of macOS, or a driver in it, used memory it should not have"
        }
        if text.contains("machine check") || text.contains("serror") || text.contains("bus error") { return "The hardware reported an error" }
        return nil
    }

    // MARK: Helpers

    /// One line, no control characters, at most `limit` characters. Nil when nothing is left.
    static func clean(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let line = String(String.UnicodeScalarView(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
            .trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }

    /// "2026-12-24 08:24:03.1234 +0530" or without the fraction.
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let plain = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: plain)
    }
}

/// The DiagnosticReports folders: this user's and the Mac's.
public struct CrashReportFolders: Sendable {
    public let folders: [URL]
    /// The largest full report sent to a console, and the most read of a file to parse it.
    public static let maximumText = 512 * 1024
    static let maximumFile = 8 * 1024 * 1024

    public init(folders: [URL]) { self.folders = folders }

    public static func system() -> CrashReportFolders {
        CrashReportFolders(folders: [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true),
                                     URL(fileURLWithPath: "/Library/Logs/DiagnosticReports", isDirectory: true)])
    }

    /// Reports written after `date` whose names are not in `known`, oldest first. `known` gains every name looked at.
    func new(after date: Date, known: inout Set<String>) -> [FoundReport] {
        var found: [FoundReport] = []
        for folder in folders {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
            for file in files where ["ips", "crash", "panic"].contains(file.pathExtension) && !known.contains(file.lastPathComponent) {
                guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let modified = values.contentModificationDate else { continue }
                known.insert(file.lastPathComponent)
                guard modified > date, (values.fileSize ?? 0) <= Self.maximumFile, let data = try? Data(contentsOf: file),
                      let report = CrashReportParser.parse(data, fileName: file.lastPathComponent, modified: modified) else { continue }
                found.append(report)
            }
        }
        return found.sorted { $0.time < $1.time }
    }

    /// The whole report, cut at 512 KB. Only a plain file name in one of the folders is ever read. macOS moves older
    /// reports to `Retired`. Nil when it is gone.
    func text(of fileName: String) -> String? {
        guard !fileName.isEmpty, !fileName.contains("/"), fileName != "..", fileName != "." else { return nil }
        for folder in folders.flatMap({ [$0, $0.appendingPathComponent("Retired", isDirectory: true)] }) {
            guard let handle = try? FileHandle(forReadingFrom: folder.appendingPathComponent(fileName)) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: Self.maximumText + 1) else { continue }
            let text = String(decoding: data.prefix(Self.maximumText), as: UTF8.self)
            return data.count > Self.maximumText ? text + "\n… (cut: the rest is in the file on the Mac)" : text
        }
        return nil
    }
}

/// `last shutdown`: when macOS was shut down or restarted properly.
public enum ShutdownLog {
    /// Lines such as `shutdown time                 Thu Dec 25 10:04` (no year, local time). Dates are the newest ones not after `now`.
    public static func parse(_ text: String, now: Date, calendar: Calendar = .current) -> [Date] {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return text.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("shutdown") else { return nil }
            let words = line.split(separator: " ").map(String.init)
            guard let month = words.firstIndex(where: { months.contains($0) }), words.count > month + 2,
                  let day = Int(words[month + 1]) else { return nil }
            let clock = words[month + 2].split(separator: ":").compactMap { Int($0) }
            guard clock.count >= 2, let index = months.firstIndex(of: words[month]) else { return nil }
            let year = calendar.component(.year, from: now)
            for year in [year, year - 1] {
                if let date = calendar.date(from: DateComponents(year: year, month: index + 1, day: day, hour: clock[0], minute: clock[1])),
                   date <= now.addingTimeInterval(60) { return date }
            }
            return nil
        }
    }
}
