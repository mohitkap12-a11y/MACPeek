import Foundation

/// One pass over the home folder, outside Library: big files, files big enough to compare for duplicates, and project
/// folders that tools rebuild (node_modules, SwiftPM's .build, Cargo's target). Hidden folders, app bundles and photo or
/// music libraries are not entered.
struct HomeWalk {
    enum ProjectKind: Sendable {
        case nodeModules, swiftBuild, cargoTarget

        var folder: String {
            switch self {
            case .nodeModules: return "node_modules"
            case .swiftBuild: return ".build"
            case .cargoTarget: return "target"
            }
        }

        var manifest: String {
            switch self {
            case .nodeModules: return "package.json"
            case .swiftBuild: return "Package.swift"
            case .cargoTarget: return "Cargo.toml"
            }
        }

        var rule: String {
            switch self {
            case .nodeModules: return "project.nodeModules"
            case .swiftBuild: return "project.swiftBuild"
            case .cargoTarget: return "project.cargoTarget"
            }
        }

        var detail: String {
            switch self {
            case .nodeModules: return "The project's installed packages. `npm install` (or yarn, pnpm, bun) brings them back."
            case .swiftBuild: return "Swift Package Manager's build folder. The next `swift build` recreates it."
            case .cargoTarget: return "Cargo's build folder. The next `cargo build` recreates it."
            }
        }
    }

    struct Project: Sendable { let path: String; let projectPath: String; let kind: ProjectKind }
    struct File: Sendable { let path: String; let bytes: UInt64; let logicalBytes: UInt64; let modified: Date? }

    let home: String
    let settings: CleanSettings
    /// A scan reads at most this many entries, so a huge home folder can't keep it running for ever.
    var limit = 2_000_000

    private(set) var projects: [Project] = []
    private(set) var large: [File] = []
    private(set) var duplicateCandidates: [File] = []
    private(set) var stoppedEarly = false

    init(home: String, settings: CleanSettings) {
        self.home = home
        self.settings = settings
    }

    /// Walks each top folder of the home folder on a thread of its own (`Bounded`), so a folder macOS does not answer
    /// for is skipped after `settings.folderTimeLimit` seconds without progress. `canOpenGuarded` (Full Disk Access)
    /// lets it into Desktop, Documents and Downloads; without it they are never opened, so no permission prompt appears.
    mutating func run(isClaimed: @escaping @Sendable (String) -> Bool, canOpenGuarded: Bool, skipped: inout [CleanSkip]) {
        for name in (FileSizer.children(home) ?? []).sorted() {
            if Task.isCancelled { return }
            if CleanRules.skippedHomeFolders.contains(name) || name.hasPrefix(".") { continue }
            let top = (home as NSString).appendingPathComponent(name)
            if CleanRules.guardedHomeFolders.contains(name), !canOpenGuarded {
                skipped.append(CleanSkip(title: name, path: top, reason: .needsFullDiskAccess))
                continue
            }
            if FileSizer.isProtected(top) {
                skipped.append(CleanSkip(title: name, path: top, reason: .notPermitted))
                continue
            }
            guard FileSizer.isDirectory(top), !FileSizer.isSymbolicLink(top) else { continue }
            let walker = TopWalk(top: top, homeDevice: Self.device(of: home), settings: settings, limit: limit - read)
            guard let result = Bounded.run(idleLimit: settings.folderTimeLimit, { flag in walker.walk(isClaimed: isClaimed, flag: flag) }) else {
                if !Task.isCancelled { skipped.append(CleanSkip(title: name, path: top, reason: .noAnswer)) }
                continue
            }
            projects += result.projects
            large += result.large
            duplicateCandidates += result.duplicateCandidates
            read += result.read
            if result.stoppedEarly { stoppedEarly = true; return }
        }
    }

    private var read = 0

    static func device(of path: String) -> UInt64? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return UInt64(info.st_dev)
    }

    /// One top folder's walk. A value, so the walk's thread shares nothing with the scan.
    struct TopWalk: Sendable {
        struct Result: Sendable {
            var projects: [Project] = []
            var large: [File] = []
            var duplicateCandidates: [File] = []
            var read = 0
            var stoppedEarly = false
        }

        let top: String
        let homeDevice: UInt64?
        let settings: CleanSettings
        let limit: Int

        func walk(isClaimed: (String) -> Bool, flag: StopFlag) -> Result {
            var result = Result()
            let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .fileAllocatedSizeKey,
                                          .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]
            guard let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: top), includingPropertiesForKeys: keys,
                                                                  options: [], errorHandler: { _, _ in true }) else { return result }
            for case let url as URL in enumerator {
                result.read += 1
                if result.read % 100 == 0, flag.tick() { return result }
                if result.read > limit { result.stoppedEarly = true; return result }
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
                let entry = url.lastPathComponent
                // Standardized, so a home under /var matches its /private/var spelling.
                let path = (url.path as NSString).standardizingPath
                if values.isDirectory == true {
                    if let kind = HomeWalk.projectKind(entry, parent: url.deletingLastPathComponent().path) {
                        result.projects.append(Project(path: path, projectPath: (path as NSString).deletingLastPathComponent, kind: kind))
                        enumerator.skipDescendants()
                    } else if entry.hasPrefix(".") || CleanRules.skippedPackageExtensions.contains(url.pathExtension.lowercased())
                                || isClaimed(path) || !isLocalAndPresent(path) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                let bytes = FileSizer.allocated(values)
                let logical = UInt64(max(values.fileSize ?? 0, 0))
                if bytes >= settings.largeFileBytes || bytes >= settings.duplicateMinimumBytes {
                    let file = File(path: path, bytes: bytes, logicalBytes: logical, modified: values.contentModificationDate)
                    if bytes >= settings.largeFileBytes { result.large.append(file) }
                    if bytes >= settings.duplicateMinimumBytes { result.duplicateCandidates.append(file) }
                }
            }
            return result
        }

        /// A folder on the home folder's own disk whose contents are on this Mac. Another disk or a network volume
        /// mounted inside, and a cloud folder whose files are not downloaded (opening it would make macOS fetch them),
        /// are not entered.
        func isLocalAndPresent(_ path: String) -> Bool {
            var info = stat()
            guard lstat(path, &info) == 0 else { return false }
            if let homeDevice, UInt64(info.st_dev) != homeDevice { return false }
            #if canImport(Darwin)
            let dataless: UInt32 = 0x4000_0000 // SF_DATALESS in <sys/stat.h>
            if info.st_flags & dataless != 0 { return false }
            #endif
            return true
        }
    }

    static func projectKind(_ name: String, parent: String) -> ProjectKind? {
        let fm = FileManager.default
        func has(_ file: String) -> Bool { fm.fileExists(atPath: (parent as NSString).appendingPathComponent(file)) }
        switch name {
        case "node_modules": return has("package.json") ? .nodeModules : nil
        case ".build": return has("Package.swift") ? .swiftBuild : nil
        case "target": return has("Cargo.toml") ? .cargoTarget : nil
        default: return nil
        }
    }
}
