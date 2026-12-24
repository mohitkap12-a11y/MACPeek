import Foundation
import MacPeekCore

/// Removes items a scan found, after checking each one again. It refuses anything outside the home folder (and the app
/// folders, for apps), any symbolic link, any folder people keep their own files in, and a personal file that changed
/// since the scan. It never asks for administrator rights.
public struct CleanExecutor: Sendable {
    public let environment: CleanEnvironment

    public init(environment: CleanEnvironment) {
        self.environment = environment
    }

    /// Folders that are never removed themselves (deleting inside some of them is fine).
    var protectedPaths: Set<String> {
        let relative = ["", "Library", "Library/Caches", "Library/Logs", "Library/Application Support", "Library/Preferences",
                        "Library/Developer", "Library/Containers", "Library/Group Containers", "Documents", "Desktop", "Downloads",
                        "Movies", "Music", "Pictures", "Public", "Applications", ".Trash", "Library/Mobile Documents", "Library/CloudStorage"]
        return Set(relative.map { ($0.isEmpty ? environment.home : environment.path($0) as String) } + environment.applicationFolders)
    }

    /// Why an item can't be removed, or nil when it can.
    public func problem(with item: CleanItem) -> String? {
        guard item.isRemovable else { return "CleanPeek doesn't remove this itself." }
        switch item.method {
        case .simulatorDevice, .simulatorRuntime:
            guard let target = item.target, SimulatorParsing.isUDID(target) else { return "That is not a simulator id." }
            if item.method == .simulatorRuntime { return nil }
        default: break
        }
        for path in item.allPaths {
            if let problem = problem(withPath: path, item: item) { return problem }
        }
        if item.path == nil && item.method != .simulatorRuntime { return "It has no path." }
        return nil
    }

    func problem(withPath path: String, item: CleanItem) -> String? {
        let standard = (path as NSString).standardizingPath
        guard path.hasPrefix("/"), standard == path else { return "Its path is not a plain absolute path." }
        let home = environment.home
        let inHome = path.hasPrefix(home + "/")
        let inApps = item.rule == "app.unused" && environment.applicationFolders.contains { path.hasPrefix($0 + "/") }
        guard inHome || inApps else { return "It is outside your home folder." }
        if protectedPaths.contains(path) && item.method != .emptyTrash {
            return "It is a folder CleanPeek never removes or empties."
        }
        if item.method == .emptyTrash && path != environment.path(".Trash") { return "It is not the Trash." }
        guard FileManager.default.fileExists(atPath: path) else { return "It is no longer there." }
        if FileSizer.isSymbolicLink(path) { return "It is a symbolic link." }
        if item.safety == .personal, let scanned = item.modified, let now = FileSizer.modified(path),
           abs(now.timeIntervalSince(scanned)) > 2 {
            return "It changed since the scan."
        }
        return nil
    }

    /// Removes the items, one at a time, and says how each went. When the Trash is one of them it is emptied last, so
    /// what this clean moved to the Trash goes with it and nothing is left for the person to empty.
    public func clean(_ items: [CleanItem], requestedBy: String) async -> CleanRun {
        let started = environment.now()
        let before = environment.volume()?.availableBytes
        var results: [CleanItemResult] = []
        let ordered = items.filter { $0.method != .emptyTrash } + items.filter { $0.method == .emptyTrash }
        for item in ordered {
            if Task.isCancelled {
                results.append(result(item, .skipped, "The clean was stopped."))
                continue
            }
            if let problem = problem(with: item) {
                results.append(result(item, .skipped, problem))
                continue
            }
            let outcome = await remove(item)
            if item.method == .emptyTrash, outcome.outcome == .deleted, outcome.message == nil {
                // The whole Trash went, so what this clean moved there is gone for good too.
                results = results.map { $0.outcome == .trashed ? $0.emptiedFromTrash() : $0 }
            }
            results.append(outcome)
        }
        return CleanRun(startedAt: started, finishedAt: environment.now(), requestedBy: requestedBy, results: results,
                        availableBefore: before, availableAfter: environment.volume()?.availableBytes)
    }

    private func result(_ item: CleanItem, _ outcome: CleanItemResult.Outcome, _ message: String? = nil, size: UInt64? = nil) -> CleanItemResult {
        CleanItemResult(itemID: item.id, title: item.title, category: item.category, sizeBytes: size ?? item.sizeBytes, outcome: outcome, message: message)
    }

    private func remove(_ item: CleanItem) async -> CleanItemResult {
        switch item.method {
        case .delete:
            guard let path = item.path else { return result(item, .failed, "It has no path.") }
            guard let error = removeTree(path) else { return result(item, .deleted) }
            return leftBehind(item, path: path, failures: nil, error: error)
        case .deleteContents, .emptyTrash:
            guard let path = item.path else { return result(item, .failed, "It has no path.") }
            var failures = 0
            var lastError: Error?
            for name in FileSizer.children(path) ?? [] {
                if Task.isCancelled { break }
                let child = (path as NSString).appendingPathComponent(name)
                if let error = removeTree(child) {
                    failures += 1
                    lastError = error
                }
            }
            guard let lastError else { return result(item, .deleted) }
            return leftBehind(item, path: path, failures: failures, error: lastError)
        case .trash:
            var moved = 0
            var lastError: String?
            for path in item.allPaths {
                do {
                    try environment.trash(path)
                    moved += 1
                } catch { lastError = error.localizedDescription }
            }
            if moved == item.allPaths.count { return result(item, .trashed) }
            if moved == 0 { return result(item, .failed, "It could not be moved to the Trash: \(lastError ?? "unknown error").") }
            return result(item, .trashed, "\(item.allPaths.count - moved) of its files could not be moved to the Trash.")
        case .simulatorDevice:
            guard let udid = item.target else { return result(item, .failed, "No simulator id.") }
            return await simctl(["delete", udid], item: item)
        case .simulatorRuntime:
            guard let id = item.target else { return result(item, .failed, "No runtime id.") }
            return await simctl(["runtime", "delete", id], item: item)
        case .openPeek, .infoOnly:
            return result(item, .skipped, "CleanPeek doesn't remove this itself.")
        }
    }

    /// Removes a file or folder and, when something in it can't go, everything else in it. Returns the last error, or nil
    /// when all of it went. The person's own read-only folders are made writable first; links are removed, not followed.
    private func removeTree(_ path: String) -> Error? {
        let fm = FileManager.default
        let first: Error
        do {
            try fm.removeItem(atPath: path)
            return nil
        } catch { first = error }
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        guard info.st_mode & S_IFMT == S_IFDIR, !Task.isCancelled else { return first }
        if info.st_uid == getuid(), info.st_mode & S_IRWXU != S_IRWXU { _ = chmod(path, info.st_mode & 0o7777 | S_IRWXU) }
        var last: Error?
        for name in FileSizer.children(path) ?? [] {
            if Task.isCancelled { return last ?? first }
            if let error = removeTree((path as NSString).appendingPathComponent(name)) { last = error }
        }
        if let last { return last }
        do {
            try fm.removeItem(atPath: path)
            return nil
        } catch { return error }
    }

    /// A removal that left files behind: `partial` when some space came back, `failed` when none did, with why they
    /// stayed. `failures` is how many of the folder's entries stayed, when it was emptied entry by entry.
    private func leftBehind(_ item: CleanItem, path: String, failures: Int?, error: Error) -> CleanItemResult {
        let left = FileSizer.measure(path).bytes
        let whole = item.sizeBytes + (item.blocked?.bytes ?? 0)
        let freed = whole > left ? whole - left : 0
        let outcome: CleanItemResult.Outcome = freed == 0 ? .failed : left == 0 && item.blocked == nil ? .deleted : .partial
        let message = Self.leftBehindMessage(path: path, failures: failures, error: error, foreignOwned: Self.foreignOwned(in: path))
        return result(item, outcome, message, size: freed)
    }

    /// Why files stayed, and what to do. Files another account owns (most often left by a command run with sudo) are
    /// named as the cause, since CleanPeek never uses administrator rights; quitting an app would not help with them.
    static func leftBehindMessage(path: String, failures: Int?, error: Error, foreignOwned: Bool) -> String {
        let what = failures.map { "\($0) \($0 == 1 ? "item" : "items") in this folder" } ?? "Some files"
        if foreignOwned, let command = CleanBlock.Reason.otherOwner.command(for: path) {
            return "\(what) stayed because another user account owns them, often from a command run with sudo. "
                + "CleanPeek doesn't use administrator rights. Make them yours again in Terminal with "
                + "\(command), then clean again."
        }
        if isPermissionError(error) {
            return "\(what) stayed because macOS didn't allow removing them (\(error.localizedDescription)). "
                + "They may be locked or protected by macOS."
        }
        return "\(what) stayed (\(error.localizedDescription)). If an app is using them, quit it and clean again."
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(error.code) {
            return true
        }
        if error.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)].contains(error.code) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error { return isPermissionError(underlying) }
        return false
    }

    /// Whether anything at or under `path` belongs to another user. Symbolic links are not followed.
    static func foreignOwned(in path: String, uid: uid_t = getuid()) -> Bool {
        func owner(_ path: String) -> uid_t? {
            var info = stat()
            return lstat(path, &info) == 0 ? info.st_uid : nil
        }
        if let first = owner(path), first != uid { return true }
        guard let walk = FileManager.default.enumerator(atPath: path) else { return false }
        while let relative = walk.nextObject() as? String {
            if let found = owner((path as NSString).appendingPathComponent(relative)), found != uid { return true }
        }
        return false
    }

    private func simctl(_ arguments: [String], item: CleanItem) async -> CleanItemResult {
        do {
            let output = try await environment.runner.run("/usr/bin/xcrun", ["simctl"] + arguments)
            if output.status == 0 { return result(item, .deleted) }
            let message = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return result(item, .failed, message.isEmpty ? "simctl ended with status \(output.status)." : message)
        } catch {
            return result(item, .failed, error.localizedDescription)
        }
    }
}

/// The last 50 cleans, as JSON readable only by this user.
public struct CleanLogStore: Sendable {
    public static let limit = 50
    private let filePath: String

    public init(directory: URL) {
        filePath = directory.appendingPathComponent("clean-log.json").path
    }

    public func load() -> [CleanRun] {
        guard let data = FileManager.default.contents(atPath: filePath),
              let runs = try? JSONDecoder().decode([CleanRun].self, from: data) else { return [] }
        return runs
    }

    public func append(_ run: CleanRun) {
        let runs = Array(([run] + load()).prefix(Self.limit))
        guard let data = try? JSONEncoder().encode(runs) else { return }
        let url = URL(fileURLWithPath: filePath)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.createFile(atPath: filePath, contents: data, attributes: [.posixPermissions: 0o600]) == false {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Cleaning only the safe items on a schedule. Off unless the person turns it on.
public struct CleanSchedule: Equatable, Codable, Sendable {
    public enum Frequency: String, Codable, Sendable, CaseIterable, Identifiable {
        case off, weekly, monthly
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .off: return "Off"
            case .weekly: return "Weekly"
            case .monthly: return "Monthly"
            }
        }
        var interval: TimeInterval? {
            switch self {
            case .off: return nil
            case .weekly: return 7 * 86_400
            case .monthly: return 30 * 86_400
            }
        }
    }

    public var frequency: Frequency
    public var lastRun: Date?

    public init(frequency: Frequency = .off, lastRun: Date? = nil) {
        self.frequency = frequency
        self.lastRun = lastRun
    }

    /// Due when it is on and the last run is older than the interval. The first run waits one interval from when it
    /// was turned on (`lastRun` is set then), so turning it on never cleans at once.
    public func isDue(now: Date) -> Bool {
        guard let interval = frequency.interval else { return false }
        guard let lastRun else { return true }
        return now.timeIntervalSince(lastRun) >= interval
    }

    /// What a scheduled clean removes: safe items ticked by default that come back by themselves. Nothing goes to the
    /// Trash and no personal file is touched.
    public static func eligible(_ item: CleanItem) -> Bool {
        item.safety == .safe && item.isSelectedByDefault && item.note == nil
            && [.delete, .deleteContents, .simulatorDevice].contains(item.method)
    }
}
