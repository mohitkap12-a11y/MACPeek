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

    struct Project { let path: String; let projectPath: String; let kind: ProjectKind }
    struct File { let path: String; let bytes: UInt64; let logicalBytes: UInt64; let modified: Date? }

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

    mutating func run(isClaimed: (String) -> Bool, skipped: inout [CleanSkip]) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .fileAllocatedSizeKey,
                                      .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]
        for name in (FileSizer.children(home) ?? []).sorted() {
            if CleanRules.skippedHomeFolders.contains(name) || name.hasPrefix(".") { continue }
            let top = (home as NSString).appendingPathComponent(name)
            if FileSizer.isProtected(top) {
                skipped.append(CleanSkip(title: name, path: top, reason: .notPermitted))
                continue
            }
            guard FileSizer.isDirectory(top), !FileSizer.isSymbolicLink(top) else { continue }
            guard let enumerator = fm.enumerator(at: URL(fileURLWithPath: top), includingPropertiesForKeys: keys, options: [],
                                                 errorHandler: { _, _ in true }) else { continue }
            var count = 0
            for case let url as URL in enumerator {
                count += 1
                if count % 1000 == 0, Task.isCancelled { return }
                if count > limit { stoppedEarly = true; return }
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
                let entry = url.lastPathComponent
                // Standardized, so a home under /var matches its /private/var spelling.
                let path = (url.path as NSString).standardizingPath
                if values.isDirectory == true {
                    if let kind = projectKind(entry, parent: url.deletingLastPathComponent().path) {
                        projects.append(Project(path: path, projectPath: (path as NSString).deletingLastPathComponent, kind: kind))
                        enumerator.skipDescendants()
                    } else if entry.hasPrefix(".") || CleanRules.skippedPackageExtensions.contains(url.pathExtension.lowercased())
                                || isClaimed(path) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                let bytes = FileSizer.allocated(values)
                let logical = UInt64(max(values.fileSize ?? 0, 0))
                if bytes >= settings.largeFileBytes || bytes >= settings.duplicateMinimumBytes {
                    let file = File(path: path, bytes: bytes, logicalBytes: logical, modified: values.contentModificationDate)
                    if bytes >= settings.largeFileBytes { large.append(file) }
                    if bytes >= settings.duplicateMinimumBytes { duplicateCandidates.append(file) }
                }
            }
        }
    }

    private func projectKind(_ name: String, parent: String) -> ProjectKind? {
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
