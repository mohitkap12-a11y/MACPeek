import Foundation

/// The size of a file or folder on disk.
public struct FileMeasure: Equatable, Sendable {
    /// Allocated bytes (what removing it gives back; a file iCloud evicted counts as nothing).
    public var bytes: UInt64 = 0
    public var files = 0
    /// Newest modification of anything inside.
    public var newest: Date?
    /// Some entries could not be read (permission), so the size is a lower bound.
    public var incomplete = false
    /// What this account can't remove, by allocated size, and why (the first reason found).
    public var blockedBytes: UInt64 = 0
    public var blockedReason: CleanBlock.Reason?

    public init() {}

    var block: CleanBlock? { blockedReason.map { CleanBlock(bytes: blockedBytes, reason: $0) } }

    mutating func block(_ reason: CleanBlock.Reason, bytes: UInt64 = 0) {
        blockedBytes += bytes
        blockedReason = blockedReason ?? reason
    }

    mutating func add(_ other: FileMeasure) {
        bytes += other.bytes
        files += other.files
        if let date = other.newest, date > (newest ?? .distantPast) { newest = date }
        incomplete = incomplete || other.incomplete
        if let reason = other.blockedReason { block(reason, bytes: other.blockedBytes) }
    }
}

/// Walks folders without following symbolic links.
public enum FileSizer {
    static let keys: [URLResourceKey] = lockKeys + [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileAllocatedSizeKey,
                                         .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]

    #if canImport(Darwin)
    private static let lockKeys: [URLResourceKey] = [.isUserImmutableKey, .isSystemImmutableKey]
    private static func isLocked(_ values: URLResourceValues) -> Bool { values.isUserImmutable == true || values.isSystemImmutable == true }
    #else
    private static let lockKeys: [URLResourceKey] = []
    private static func isLocked(_ values: URLResourceValues) -> Bool { false }
    #endif

    /// Why this account can't remove what is directly in a folder, or nil when it can. Its own read-only folders (Go's
    /// module cache) don't count: the clean makes them writable first.
    public static func folderBlock(_ path: String) -> CleanBlock.Reason? {
        if access(path, W_OK | X_OK) == 0 { return nil }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid != getuid() else { return nil }
        return .otherOwner
    }

    private static func lockBlock(_ url: URL) -> CleanBlock.Reason? {
        guard !lockKeys.isEmpty, let values = try? url.resourceValues(forKeys: Set(lockKeys)) else { return nil }
        return isLocked(values) ? .locked : nil
    }

    /// Why a folder that could not be opened can't be cleaned; nil for the person's own that only lacks its permissions,
    /// which the clean sets.
    private static func unreadable(_ path: String, _ folderBlock: (String) -> CleanBlock.Reason?) -> CleanBlock.Reason? {
        if let reason = folderBlock(path) { return reason }
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return info.st_uid == getuid() && info.st_mode & (S_IRUSR | S_IXUSR) != S_IRUSR | S_IXUSR ? nil : .notReadable
    }

    /// Why this account can't move `path` to the Trash, or nil when it can.
    public static func moveBlock(_ path: String) -> CleanBlock.Reason? {
        let url = URL(fileURLWithPath: path)
        if let reason = lockBlock(url) { return reason }
        if let reason = folderBlock((path as NSString).deletingLastPathComponent) { return reason }
        // Moving a folder rewrites its link to its parent, so it has to be writable too.
        return isDirectory(path) ? folderBlock(path) : nil
    }

    /// Allocated size of a file, or of everything in a folder, and how much of it this account can't remove.
    /// `folderBlock` says so for one folder; tests replace it.
    public static func measure(_ path: String, isCancelled: () -> Bool = { Task.isCancelled },
                               folderBlock: @escaping (String) -> CleanBlock.Reason? = FileSizer.folderBlock) -> FileMeasure {
        var result = FileMeasure()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return result }
        let url = URL(fileURLWithPath: path)
        if let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink == true { return result }
        if !isDirectory.boolValue {
            add(url, to: &result, inBlocked: folderBlock((path as NSString).deletingLastPathComponent))
            return result
        }
        if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]) { result.newest = values.contentModificationDate }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                              errorHandler: { url, error in
                                                                  result.incomplete = true
                                                                  if CleanExecutor.isPermissionError(error), let reason = unreadable(url.path, folderBlock) {
                                                                      result.block(reason)
                                                                  }
                                                                  return true
                                                              }) else {
            result.incomplete = true
            return result
        }
        // Only the blocked folders are kept: there are hardly ever any, and most trees have a great many folders.
        var blocked: [String: CleanBlock.Reason] = [:]
        blocked[url.path] = folderBlock(url.path) ?? lockBlock(url)
        var count = 0
        for case let child as URL in enumerator {
            count += 1
            if count % 100 == 0, isCancelled() { break }
            let parent = blocked.isEmpty ? nil : blocked[child.deletingLastPathComponent().path]
            if add(child, to: &result, inBlocked: parent), let reason = folderBlock(child.path) ?? lockBlock(child) { blocked[child.path] = reason }
        }
        return result
    }

    /// Counts one entry; true when it is a folder.
    @discardableResult
    private static func add(_ url: URL, to result: inout FileMeasure, inBlocked: CleanBlock.Reason?) -> Bool {
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { result.incomplete = true; return false }
        if values.isSymbolicLink == true { return false }
        if let date = values.contentModificationDate, date > (result.newest ?? .distantPast) { result.newest = date }
        guard values.isRegularFile == true else { return values.isDirectory == true }
        result.files += 1
        let bytes = allocated(values)
        result.bytes += bytes
        if let reason = inBlocked ?? (isLocked(values) ? .locked : nil) { result.block(reason, bytes: bytes) }
        return false
    }

    static func allocated(_ values: URLResourceValues) -> UInt64 {
        if let size = values.totalFileAllocatedSize ?? values.fileAllocatedSize { return UInt64(max(size, 0)) }
        return UInt64(max(values.fileSize ?? 0, 0))
    }

    /// The names in a folder, or nil when it can't be read (missing, or macOS refused).
    public static func children(_ path: String) -> [String]? {
        try? FileManager.default.contentsOfDirectory(atPath: path)
    }

    /// Whether a folder exists but can't be listed: macOS is protecting it.
    public static func isProtected(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return false }
        return children(path) == nil
    }

    public static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    public static func isSymbolicLink(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    public static func modified(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}
