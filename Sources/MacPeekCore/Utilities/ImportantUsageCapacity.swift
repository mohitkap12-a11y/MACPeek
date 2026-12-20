import Foundation

/// macOS's "available for important use" figure (`volumeAvailableCapacityForImportantUsage`): free space plus the
/// purgeable space macOS clears on demand, which is what Finder and System Settings call available.
///
/// macOS only works it out for a process in a logged-in session. In a background service such as `macpeek-agent`
/// it answers 0, which would read as a full disk. Anything below the space that is free right now cannot be the real
/// figure, so it is treated as not reported: callers then fall back to the free space and say purgeable is unknown.
public enum ImportantUsageCapacity {
    /// The reported figure, or nil when macOS gave none or one that cannot be right.
    /// - Parameter free: space free right now, when the caller has it.
    public static func reported<T: BinaryInteger>(_ value: T?, free: T? = nil) -> T? {
        guard let value, value > 0 else { return nil }
        if let free, value < free { return nil }
        return value
    }
}
