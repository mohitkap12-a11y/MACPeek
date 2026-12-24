import Foundation
import MacPeekCore

/// The groups CleanPeek shows, in screen order. A string on the wire, so a group added later never makes a whole
/// report unreadable for an older console (it decodes as `.other`).
public enum CleanCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case cachesAndLogs
    case trashAndInstallers
    case developer
    case apps
    case backups
    case largeFiles
    case duplicates
    /// Docker and local AI models: sizes only, removed in ContainerPeek and ModelPeek.
    case containersAndModels
    case other

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CleanCategory(rawValue: raw) ?? .other
    }

    public var title: String {
        switch self {
        case .cachesAndLogs: return "Caches and logs"
        case .trashAndInstallers: return "Trash and installers"
        case .developer: return "Developer files"
        case .apps: return "Unused apps and leftovers"
        case .backups: return "Backups and mail"
        case .largeFiles: return "Large and old files"
        case .duplicates: return "Duplicates"
        case .containersAndModels: return "Containers and models"
        case .other: return "Other"
        }
    }

    public var symbol: String {
        switch self {
        case .cachesAndLogs: return "archivebox"
        case .trashAndInstallers: return "trash"
        case .developer: return "hammer"
        case .apps: return "square.grid.2x2"
        case .backups: return "iphone"
        case .largeFiles: return "doc.richtext"
        case .duplicates: return "doc.on.doc"
        case .containersAndModels: return "shippingbox"
        case .other: return "questionmark.folder"
        }
    }

    /// One line on what the group holds and why it is (or is not) safe to remove.
    public var explanation: String {
        switch self {
        case .cachesAndLogs: return "Apps rebuild caches when they need them, and old logs and crash reports are only for troubleshooting."
        case .trashAndInstallers: return "Emptying the Trash can't be undone. Installers you already ran go to the Trash."
        case .developer: return "Build products, simulators and package downloads that Xcode and your tools fetch or rebuild again."
        case .apps: return "Apps not opened in months, with their support files, and files left behind by apps you already deleted. They go to the Trash."
        case .backups: return "iPhone and iPad backups and Mail's copies of opened attachments."
        case .largeFiles: return "Your own big files. Nothing here is ticked for you; they go to the Trash."
        case .duplicates: return "Identical copies of the same file. One copy is always kept; the others go to the Trash."
        case .containersAndModels: return "Docker data and local AI models. Remove them in ContainerPeek and ModelPeek, which know how to do it safely."
        case .other: return "Items this MacPeek does not know how to describe."
        }
    }
}

/// How sure CleanPeek is that an item can go.
public enum CleanSafety: String, Codable, Sendable, Comparable {
    /// Rebuilt or downloaded again on demand: caches, logs, build products.
    case safe
    /// Probably not needed, but worth a look: installers, old simulators, app leftovers, backups.
    case review
    /// The person's own files. Never ticked for them.
    case personal

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CleanSafety(rawValue: raw) ?? .personal
    }

    public var title: String {
        switch self {
        case .safe: return "Safe"
        case .review: return "Review"
        case .personal: return "Yours"
        }
    }

    private var order: Int { self == .safe ? 0 : (self == .review ? 1 : 2) }
    public static func < (lhs: CleanSafety, rhs: CleanSafety) -> Bool { lhs.order < rhs.order }
}

/// What removing an item does.
public enum CleanMethod: String, Codable, Sendable {
    /// Deleted for good: rebuilt on demand (a build folder, an unavailable simulator's files).
    case delete
    /// The folder stays and everything in it is deleted for good (a cache folder, the logs of one app).
    case deleteContents
    /// Moved to the Trash, so it can be put back.
    case trash
    /// The Trash itself: deleting what is in it. Can't be undone.
    case emptyTrash
    /// `xcrun simctl delete <udid>`.
    case simulatorDevice
    /// `xcrun simctl runtime delete <identifier>`.
    case simulatorRuntime
    /// Removed in another Peek (`target` names it).
    case openPeek
    /// Shown for its size only.
    case infoOnly

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CleanMethod(rawValue: raw) ?? .infoOnly
    }

    /// Whether CleanPeek removes it itself.
    public var isRemovable: Bool { self != .openPeek && self != .infoOnly }
    /// Whether the space comes back at once (not via the Trash).
    public var freesAtOnce: Bool { self == .delete || self == .deleteContents || self == .emptyTrash || self == .simulatorDevice || self == .simulatorRuntime }

    public var verb: String {
        switch self {
        case .delete, .deleteContents, .emptyTrash: return "Delete"
        case .trash: return "Move to Trash"
        case .simulatorDevice, .simulatorRuntime: return "Delete with simctl"
        case .openPeek: return "Open"
        case .infoOnly: return "Info"
        }
    }
}

/// The part of an item this account can't remove, found while its size is measured. CleanPeek cleans the rest.
public struct CleanBlock: Equatable, Codable, Sendable {
    public enum Reason: String, Codable, Sendable {
        /// In a folder another account owns, most often root after a command run with sudo.
        case otherOwner
        /// Locked in Finder (the `uchg` flag).
        case locked
        /// macOS did not let this account look inside.
        case notReadable

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Reason(rawValue: raw) ?? .notReadable
        }

        public var title: String {
            switch self {
            case .otherOwner: return "Owned by another account"
            case .locked: return "Locked"
            case .notReadable: return "Protected"
            }
        }

        public var explanation: String {
            switch self {
            case .otherOwner: return "Some folders inside belong to another account, usually after a command was run with sudo."
            case .locked: return "Files inside are locked, so macOS keeps them."
            case .notReadable: return "macOS doesn't let your account look inside."
            }
        }

        /// What the person can run in Terminal so CleanPeek can clean it. It deletes nothing. Nil when there is none.
        public func command(for path: String) -> String? {
            switch self {
            case .otherOwner: return "sudo chown -R \"$USER\" \(Self.quoted(path))"
            case .locked: return "chflags -R nouchg \(Self.quoted(path))"
            case .notReadable: return nil
            }
        }

        /// Single quotes, so nothing in a folder's name is run by the shell.
        static func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    }

    /// How much stays. 0 when it could not be measured.
    public let bytes: UInt64
    public let reason: Reason

    public init(bytes: UInt64, reason: Reason) {
        self.bytes = bytes
        self.reason = reason
    }
}

/// One thing that can be removed (or, for `openPeek` and `infoOnly`, only looked at).
public struct CleanItem: Identifiable, Equatable, Codable, Sendable {
    /// Stable for the same thing across scans: the rule and the path (or simulator id).
    public let id: String
    public let category: CleanCategory
    /// The rule that found it, e.g. `xcode.derivedData`; the Mac checks it again before removing anything.
    public let rule: String
    public let title: String
    /// What it is and why it is safe (or not) to remove.
    public let detail: String
    /// Absolute path. Nil for items that are not a folder or file (a simulator runtime).
    public let path: String?
    /// Other paths removed with it (an app's support files, one app's leftovers spread over Library).
    public let relatedPaths: [String]
    public let sizeBytes: UInt64
    public let fileCount: Int?
    /// When it was last opened, where macOS records it.
    public let lastUsed: Date?
    /// Newest modification inside it (for a file, the file's own).
    public let modified: Date?
    public let safety: CleanSafety
    public let method: CleanMethod
    /// A simulator UDID or runtime identifier, or the utility id for `openPeek`.
    public let target: String?
    public let isSelectedByDefault: Bool
    /// Something to know before removing it, e.g. "Xcode is open".
    public let note: String?
    /// Duplicates: the set it belongs to (the kept copy's path).
    public let group: String?
    /// What this account can't remove of it. `sizeBytes` is then only what can go; when nothing can, the item is
    /// `infoOnly`, with its whole size. Nil in reports from before MacPeek 2.7.
    public let blocked: CleanBlock?

    public init(id: String? = nil, category: CleanCategory, rule: String, title: String, detail: String, path: String?,
                relatedPaths: [String] = [], sizeBytes: UInt64, fileCount: Int? = nil, lastUsed: Date? = nil,
                modified: Date? = nil, safety: CleanSafety, method: CleanMethod, target: String? = nil,
                isSelectedByDefault: Bool = false, note: String? = nil, group: String? = nil,
                blocked: CleanBlock? = nil) {
        self.id = id ?? CleanItem.makeID(rule: rule, key: path ?? target ?? title)
        self.category = category
        self.rule = rule
        self.title = title
        self.detail = detail
        self.path = path
        self.relatedPaths = relatedPaths
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
        self.lastUsed = lastUsed
        self.modified = modified
        self.safety = safety
        self.method = method
        self.target = target
        self.isSelectedByDefault = isSelectedByDefault && method.isRemovable && safety != .personal
        self.note = note
        self.group = group
        self.blocked = blocked
    }

    /// The item with `block` set apart: what can go stays cleanable, unless it is less than `minimum`.
    func setting(_ block: CleanBlock, minimum: UInt64) -> CleanItem {
        let left = sizeBytes > block.bytes ? sizeBytes - block.bytes : 0
        // Without a size for what is blocked, the measured rest can still go.
        return left > 0 && left >= minimum ? resized(to: left, blocked: block) : whollyBlocked(block.reason, bytes: sizeBytes)
    }

    func resized(to bytes: UInt64, blocked: CleanBlock?) -> CleanItem {
        CleanItem(id: id, category: category, rule: rule, title: title, detail: detail, path: path, relatedPaths: relatedPaths,
                  sizeBytes: bytes, fileCount: fileCount, lastUsed: lastUsed, modified: modified, safety: safety, method: method,
                  target: target, isSelectedByDefault: isSelectedByDefault, note: note, group: group, blocked: blocked)
    }

    func whollyBlocked(_ reason: CleanBlock.Reason, bytes: UInt64) -> CleanItem {
        CleanItem(id: id, category: category, rule: rule, title: title, detail: detail, path: path, relatedPaths: relatedPaths,
                  sizeBytes: bytes, fileCount: fileCount, lastUsed: lastUsed, modified: modified, safety: safety, method: .infoOnly,
                  target: target, note: "Can't be cleaned from here. " + reason.explanation, group: group,
                  blocked: CleanBlock(bytes: bytes, reason: reason))
    }

    /// Nothing of it can be removed by this account.
    public var isWhollyBlocked: Bool { blocked != nil && method == .infoOnly }

    public static func makeID(rule: String, key: String) -> String {
        // FNV-1a: short, stable across runs and platforms (Hasher is seeded per process).
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in (rule + "|" + key).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    public var isRemovable: Bool { method.isRemovable }
    public var allPaths: [String] { (path.map { [$0] } ?? []) + relatedPaths }
}

/// A place the scan could not read, and why.
public struct CleanSkip: Equatable, Codable, Sendable, Identifiable {
    public enum Reason: String, Codable, Sendable {
        /// macOS needs Full Disk Access for it (Trash, Mail, iPhone backups).
        case needsFullDiskAccess
        /// macOS refused to let MacPeek read it.
        case notPermitted
        /// The tool that reports it is not installed or did not answer.
        case unavailable
        /// macOS did not answer in time when it was opened (a privacy prompt nobody answered, a cloud or network
        /// folder), so the scan went on without it.
        case noAnswer
        case other

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Reason(rawValue: raw) ?? .other
        }
    }

    public var id: String { title + path }
    public let title: String
    public let path: String
    public let reason: Reason

    public init(title: String, path: String, reason: Reason) {
        self.title = title
        self.path = path
        self.reason = reason
    }
}

/// The startup disk, as the scan found it.
public struct CleanVolume: Equatable, Codable, Sendable {
    public let name: String
    public let totalBytes: UInt64
    /// Free right now.
    public let availableBytes: UInt64
    /// Free once macOS removes what it can by itself (purgeable space: local snapshots, iCloud copies). Nil off macOS.
    public let availableForImportantBytes: UInt64?

    public init(name: String, totalBytes: UInt64, availableBytes: UInt64, availableForImportantBytes: UInt64? = nil) {
        self.name = name
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.availableForImportantBytes = availableForImportantBytes
    }

    public var usedBytes: UInt64 { totalBytes > availableBytes ? totalBytes - availableBytes : 0 }
    /// The reported figure, unless it cannot be right (a background service is told 0). Also covers reports sent by
    /// agents that did not check it yet.
    public var importantUsageBytes: UInt64? { ImportantUsageCapacity.reported(availableForImportantBytes, free: availableBytes) }
    /// Whether macOS said how much it can free by itself; it does not tell `macpeek-agent`.
    public var purgeableIsKnown: Bool { importantUsageBytes != nil }
    /// What macOS can free by itself; 0 when not known.
    public var purgeableBytes: UInt64 {
        guard let important = importantUsageBytes, important > availableBytes else { return 0 }
        return important - availableBytes
    }
}

/// Everything one scan found. While a scan runs, groups appear as they finish (`isScanning`, `phase`).
public struct CleanReport: Equatable, Codable, Sendable {
    /// Changes with every scan; a clean names the scan it chose from.
    public var scanID: String
    public var items: [CleanItem]
    public var skipped: [CleanSkip]
    /// Facts worth showing that are not items, e.g. Time Machine local snapshots.
    public var notes: [String]
    public var volume: CleanVolume?
    /// Whether MacPeek (or macpeek-agent) has Full Disk Access. Nil where it can't be told.
    public var fullDiskAccess: Bool?
    public var startedAt: Date?
    public var finishedAt: Date?
    public var isScanning: Bool
    /// What the running scan is looking at, e.g. "Developer files".
    public var phase: String?
    /// The most recent clean on this Mac.
    public var lastRun: CleanRun?

    public init(scanID: String = "", items: [CleanItem] = [], skipped: [CleanSkip] = [], notes: [String] = [],
                volume: CleanVolume? = nil, fullDiskAccess: Bool? = nil, startedAt: Date? = nil, finishedAt: Date? = nil,
                isScanning: Bool = false, phase: String? = nil, lastRun: CleanRun? = nil) {
        self.scanID = scanID
        self.items = items
        self.skipped = skipped
        self.notes = notes
        self.volume = volume
        self.fullDiskAccess = fullDiskAccess
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.isScanning = isScanning
        self.phase = phase
        self.lastRun = lastRun
    }

    public var hasScanned: Bool { finishedAt != nil }

    public func items(in category: CleanCategory) -> [CleanItem] { items.filter { $0.category == category } }

    /// What `items(in:)` lists apart from items nothing can be removed of, which `blockedItems` holds.
    public func listedItems(in category: CleanCategory) -> [CleanItem] { items(in: category).filter { !$0.isWhollyBlocked } }

    /// Items this account can't remove, or not all of, largest first.
    public var blockedItems: [CleanItem] {
        items.filter { $0.blocked != nil }.sorted { ($0.blocked?.bytes ?? 0) > ($1.blocked?.bytes ?? 0) }
    }

    /// Groups with something in them, in screen order.
    public var categories: [CleanCategory] { CleanCategory.allCases.filter { category in items.contains { $0.category == category } } }

    public func bytes(where include: (CleanItem) -> Bool) -> UInt64 { items.filter(include).reduce(0) { $0 + $1.sizeBytes } }

    /// What can safely go: the items ticked by default.
    public var recommendedBytes: UInt64 { bytes { $0.isSelectedByDefault } }
    /// Everything CleanPeek can remove itself.
    public var removableBytes: UInt64 { bytes { $0.isRemovable } }
    public var defaultSelection: Set<String> { Set(items.filter(\.isSelectedByDefault).map(\.id)) }

    /// What removing `selection` would do: space freed at once, and space moved to the Trash (freed once it is emptied).
    /// With the Trash ticked, it is emptied last, so what goes to the Trash is freed at once too.
    public func estimate(_ selection: Set<String>) -> CleanEstimate {
        var estimate = CleanEstimate()
        let chosen = items.filter { selection.contains($0.id) && $0.isRemovable }
        estimate.emptiesTrash = chosen.contains { $0.method == .emptyTrash }
        for item in chosen {
            estimate.itemCount += 1
            if item.method.freesAtOnce || estimate.emptiesTrash { estimate.freedBytes += item.sizeBytes } else { estimate.trashedBytes += item.sizeBytes }
        }
        if let volume {
            estimate.availableAfterBytes = volume.availableBytes + estimate.freedBytes
        }
        return estimate
    }
}

public struct CleanEstimate: Equatable, Codable, Sendable {
    public var itemCount = 0
    /// Space that comes back as soon as the clean finishes.
    public var freedBytes: UInt64 = 0
    /// Space moved to the Trash: it comes back once the Trash is emptied.
    public var trashedBytes: UInt64 = 0
    /// Free space after the clean (the Trash not emptied, unless it is ticked).
    public var availableAfterBytes: UInt64?
    /// The Trash is ticked: it is emptied last, with what this clean moves there.
    public var emptiesTrash = false

    public init() {}
    public var totalBytes: UInt64 { freedBytes + trashedBytes }
}

/// What a clean was asked to remove: item ids from one scan.
public struct CleanRequest: Equatable, Codable, Sendable {
    public let scanID: String
    public let itemIDs: [String]

    public init(scanID: String, itemIDs: [String]) {
        self.scanID = scanID
        self.itemIDs = itemIDs
    }
}

/// The body of `clean.report`.
public struct CleanReportRequest: Equatable, Codable, Sendable {
    /// Scan again now instead of answering from the last scan.
    public var refresh: Bool
    public init(refresh: Bool = false) { self.refresh = refresh }
}

/// How one item went.
public struct CleanItemResult: Equatable, Codable, Sendable, Identifiable {
    public enum Outcome: String, Codable, Sendable {
        /// `partial`: some of it was deleted and the rest stayed; `sizeBytes` is what was freed, `message` says why the
        /// rest stayed. Consoles from before 2.6.2 read it as `failed`.
        case deleted, trashed, partial, failed, skipped

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Outcome(rawValue: raw) ?? .failed
        }
    }

    public var id: String { itemID }
    public let itemID: String
    public let title: String
    public let category: CleanCategory
    public let sizeBytes: UInt64
    public let outcome: Outcome
    /// Why it failed or was skipped; for partial results, what could not be removed.
    public let message: String?

    public init(itemID: String, title: String, category: CleanCategory, sizeBytes: UInt64, outcome: Outcome, message: String? = nil) {
        self.itemID = itemID
        self.title = title
        self.category = category
        self.sizeBytes = sizeBytes
        self.outcome = outcome
        self.message = message
    }

    /// Moved to the Trash, and the same clean then emptied the Trash: deleted for good.
    func emptiedFromTrash() -> CleanItemResult {
        CleanItemResult(itemID: itemID, title: title, category: category, sizeBytes: sizeBytes, outcome: .deleted,
                        message: message.map { $0 + " The rest was deleted when the Trash was emptied." })
    }
}

/// One clean, for the run log.
public struct CleanRun: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let startedAt: Date
    public let finishedAt: Date
    /// "You", a console's name, or "Schedule".
    public let requestedBy: String
    public let results: [CleanItemResult]
    /// Free space before and after, as the volume reported it. Nil when it could not be read.
    public let availableBefore: UInt64?
    public let availableAfter: UInt64?

    public init(id: String = UUID().uuidString, startedAt: Date, finishedAt: Date, requestedBy: String,
                results: [CleanItemResult], availableBefore: UInt64? = nil, availableAfter: UInt64? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.requestedBy = requestedBy
        self.results = results
        self.availableBefore = availableBefore
        self.availableAfter = availableAfter
    }

    public var deletedBytes: UInt64 { results.filter { $0.outcome == .deleted || $0.outcome == .partial }.reduce(0) { $0 + $1.sizeBytes } }
    public var trashedBytes: UInt64 { results.filter { $0.outcome == .trashed }.reduce(0) { $0 + $1.sizeBytes } }
    public var failedCount: Int { results.filter { $0.outcome == .failed || $0.outcome == .skipped }.count }
    /// Items only partly removed: some of each stayed.
    public var partialCount: Int { results.filter { $0.outcome == .partial }.count }
    /// Every item went in full.
    public var isComplete: Bool { failedCount == 0 && partialCount == 0 }
    /// What the volume says came back, when both readings exist; otherwise the deleted items' sizes.
    public var freedBytes: UInt64 {
        if let before = availableBefore, let after = availableAfter, after > before { return after - before }
        return deletedBytes
    }

    public var summary: String {
        var parts: [String] = []
        if deletedBytes > 0 { parts.append("deleted \(CleanBytes.text(deletedBytes))") }
        if trashedBytes > 0 { parts.append("moved \(CleanBytes.text(trashedBytes)) to the Trash") }
        if partialCount > 0 { parts.append("\(partialCount) only partly removed") }
        if failedCount > 0 { parts.append("\(failedCount) not removed") }
        if parts.isEmpty { return "Nothing was removed" }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// A short reading for lists and the fleet: what one Mac could free.
public struct CleanSummary: Equatable, Codable, Sendable {
    public let recommendedBytes: UInt64
    public let removableBytes: UInt64
    public let scannedAt: Date?
    public init(recommendedBytes: UInt64, removableBytes: UInt64, scannedAt: Date?) {
        self.recommendedBytes = recommendedBytes
        self.removableBytes = removableBytes
        self.scannedAt = scannedAt
    }
}

public extension CleanReport {
    var summary: CleanSummary { CleanSummary(recommendedBytes: recommendedBytes, removableBytes: removableBytes, scannedAt: finishedAt) }
}

/// Byte counts as people read them (decimal, like Finder).
public enum CleanBytes {
    public static func text(_ bytes: UInt64) -> String {
        let units = ["bytes", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1000 && unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        if unit == 0 { return "\(bytes) bytes" }
        return value >= 100 || unit == 1 ? String(format: "%.0f %@", value, units[unit]) : String(format: "%.1f %@", value, units[unit])
    }
}
