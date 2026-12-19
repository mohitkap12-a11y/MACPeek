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

    public init() {}

    mutating func add(_ other: FileMeasure) {
        bytes += other.bytes
        files += other.files
        if let date = other.newest, date > (newest ?? .distantPast) { newest = date }
        incomplete = incomplete || other.incomplete
    }
}

/// Walks folders without following symbolic links.
public enum FileSizer {
    static let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileAllocatedSizeKey,
                                         .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]

    /// Allocated size of a file, or of everything in a folder.
    public static func measure(_ path: String, isCancelled: () -> Bool = { Task.isCancelled }) -> FileMeasure {
        var result = FileMeasure()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return result }
        let url = URL(fileURLWithPath: path)
        if let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink == true { return result }
        if !isDirectory.boolValue {
            add(url, to: &result)
            return result
        }
        if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]) { result.newest = values.contentModificationDate }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                              errorHandler: { _, _ in result.incomplete = true; return true }) else {
            result.incomplete = true
            return result
        }
        var count = 0
        for case let child as URL in enumerator {
            count += 1
            if count % 2000 == 0, isCancelled() { break }
            add(child, to: &result)
        }
        return result
    }

    private static func add(_ url: URL, to result: inout FileMeasure) {
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { result.incomplete = true; return }
        if values.isSymbolicLink == true { return }
        if let date = values.contentModificationDate, date > (result.newest ?? .distantPast) { result.newest = date }
        guard values.isRegularFile == true else { return }
        result.files += 1
        result.bytes += allocated(values)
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
