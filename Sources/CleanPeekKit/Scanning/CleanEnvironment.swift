import Foundation
import MacPeekCore

/// What the scanner and the cleaner need from the Mac. `system()` is the real Mac; tests point `home` at a temporary
/// folder and fake the tools.
public struct CleanEnvironment: Sendable {
    /// The person's home folder. Everything CleanPeek removes is inside it, except apps in /Applications.
    public var home: String
    /// Folders apps are installed in, searched for unused apps.
    public var applicationFolders: [String]
    /// Folders whose apps count as installed (with `applicationFolders`), so their files are never leftovers.
    public var systemApplicationFolders: [String]
    public var runner: CommandRunning
    /// When an app or file was last opened (Spotlight's record on macOS). Nil when unknown.
    public var lastUsed: @Sendable (String) -> Date?
    /// Whether an app with this bundle identifier is installed anywhere macOS knows of.
    public var isAppInstalled: @Sendable (String) -> Bool
    /// Whether this process can read what Full Disk Access protects. Nil when it can't be told.
    public var hasFullDiskAccess: @Sendable () -> Bool?
    /// Measures a file or folder; stops early when the flag says so. Tests replace it to stand in for a folder that
    /// never answers.
    public var measure: @Sendable (String, StopFlag) -> FileMeasure
    /// Moves a path to the Trash.
    public var trash: @Sendable (String) throws -> Void
    /// The startup volume.
    public var volume: @Sendable () -> CleanVolume?
    public var now: @Sendable () -> Date
    public var settings: CleanSettings

    public init(home: String, applicationFolders: [String] = [], systemApplicationFolders: [String] = [],
                runner: CommandRunning = ShellCommand(timeout: 60), lastUsed: @escaping @Sendable (String) -> Date? = { _ in nil },
                isAppInstalled: @escaping @Sendable (String) -> Bool = { _ in true },
                hasFullDiskAccess: @escaping @Sendable () -> Bool? = { nil },
                measure: @escaping @Sendable (String, StopFlag) -> FileMeasure = { path, flag in
                    FileSizer.measure(path, isCancelled: { flag.tick() })
                },
                trash: @escaping @Sendable (String) throws -> Void = CleanEnvironment.systemTrash,
                volume: @escaping @Sendable () -> CleanVolume? = { nil },
                now: @escaping @Sendable () -> Date = { Date() }, settings: CleanSettings = CleanSettings()) {
        self.home = (home as NSString).standardizingPath
        self.applicationFolders = applicationFolders
        self.systemApplicationFolders = systemApplicationFolders
        self.runner = runner
        self.lastUsed = lastUsed
        self.isAppInstalled = isAppInstalled
        self.hasFullDiskAccess = hasFullDiskAccess
        self.measure = measure
        self.trash = trash
        self.volume = volume
        self.now = now
        self.settings = settings
    }

    public func path(_ relative: String) -> String { (home as NSString).appendingPathComponent(relative) }

    /// The real Mac, for the person running this process.
    public static func system(settings: CleanSettings = CleanSettings()) -> CleanEnvironment {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return CleanEnvironment(
            home: home,
            applicationFolders: ["/Applications", (home as NSString).appendingPathComponent("Applications")],
            systemApplicationFolders: ["/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
                                       "/System/Library/CoreServices"],
            runner: ShellCommand(timeout: 120),
            lastUsed: SpotlightDates.lastUsed,
            isAppInstalled: InstalledApps.isInstalled,
            hasFullDiskAccess: FullDiskAccess.check,
            trash: CleanEnvironment.systemTrash,
            volume: { CleanVolumeReader.read(path: home) },
            settings: settings)
    }

    public static let systemTrash: @Sendable (String) throws -> Void = { path in
        #if os(macOS)
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }
}

/// Thresholds people can change.
public struct CleanSettings: Equatable, Codable, Sendable {
    /// Files at least this big are listed under Large and old files.
    public var largeFileBytes: UInt64 = 500_000_000
    /// A file or app not opened for this many days counts as old or unused.
    public var oldAfterDays = 180
    /// A project's node_modules or build folder untouched for this many days is ticked.
    public var staleProjectDays = 30
    /// Duplicates are looked for among files at least this big.
    public var duplicateMinimumBytes: UInt64 = 10_000_000
    /// Folders smaller than this are left out, so the list stays readable.
    public var minimumItemBytes: UInt64 = 1_000_000
    /// Look through the home folder for large files, duplicates and project folders (the slow part of a scan).
    public var scanHomeFolder = true
    /// Seconds a folder may go without answering (no file read) before the scan goes on without it.
    public var folderTimeLimit: TimeInterval = 90

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = CleanSettings()
        largeFileBytes = try container.decodeIfPresent(UInt64.self, forKey: .largeFileBytes) ?? d.largeFileBytes
        oldAfterDays = try container.decodeIfPresent(Int.self, forKey: .oldAfterDays) ?? d.oldAfterDays
        staleProjectDays = try container.decodeIfPresent(Int.self, forKey: .staleProjectDays) ?? d.staleProjectDays
        duplicateMinimumBytes = try container.decodeIfPresent(UInt64.self, forKey: .duplicateMinimumBytes) ?? d.duplicateMinimumBytes
        minimumItemBytes = try container.decodeIfPresent(UInt64.self, forKey: .minimumItemBytes) ?? d.minimumItemBytes
        scanHomeFolder = try container.decodeIfPresent(Bool.self, forKey: .scanHomeFolder) ?? d.scanHomeFolder
        folderTimeLimit = try container.decodeIfPresent(TimeInterval.self, forKey: .folderTimeLimit) ?? d.folderTimeLimit
    }
}

/// Free space on the volume holding a path.
public enum CleanVolumeReader {
    public static func read(path: String) -> CleanVolume? {
        #if os(macOS)
        let url = URL(fileURLWithPath: path)
        if let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                                         .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey]),
           let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity {
            return CleanVolume(name: values.volumeLocalizedName ?? "Startup disk", totalBytes: UInt64(max(total, 0)),
                               availableBytes: UInt64(max(available, 0)),
                               availableForImportantBytes: ImportantUsageCapacity.reported(values.volumeAvailableCapacityForImportantUsage.map { Int64($0) },
                                                                                            free: Int64(available)).map { UInt64($0) })
        }
        #endif
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: path),
              let total = (attributes[.systemSize] as? NSNumber)?.uint64Value,
              let free = (attributes[.systemFreeSize] as? NSNumber)?.uint64Value else { return nil }
        return CleanVolume(name: "Startup disk", totalBytes: total, availableBytes: free)
    }
}

/// Full Disk Access can't be asked about directly; a file only it opens can be tried.
public enum FullDiskAccess {
    public static let probePath = "/Library/Application Support/com.apple.TCC/TCC.db"

    public static let check: @Sendable () -> Bool? = {
        #if os(macOS)
        guard FileManager.default.fileExists(atPath: probePath) else { return nil }
        guard let handle = FileHandle(forReadingAtPath: probePath) else { return false }
        try? handle.close()
        return true
        #else
        return nil
        #endif
    }
}
