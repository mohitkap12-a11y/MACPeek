import Foundation
import MacPeekCore

/// One group's results, handed over as soon as it is done so a screen can fill in while the scan runs.
public struct CleanScanUpdate: Sendable {
    public let phase: String
    public var items: [CleanItem] = []
    public var skipped: [CleanSkip] = []
    public var notes: [String] = []
}

/// Finds what can be removed. Reads only: nothing is changed by a scan. Each place is claimed by the first rule that
/// finds it, so nothing is counted twice.
public struct CleanScanner: Sendable {
    public let environment: CleanEnvironment

    public init(environment: CleanEnvironment) {
        self.environment = environment
    }

    /// Runs every group in turn. `update` gets each group's results as it finishes; the full report is returned.
    public func scan(id: String = UUID().uuidString,
                     update: @Sendable (CleanScanUpdate) async -> Void = { _ in }) async -> CleanReport {
        let started = environment.now()
        var report = CleanReport(scanID: id, volume: environment.volume(), fullDiskAccess: environment.hasFullDiskAccess(),
                                 startedAt: started, isScanning: true)
        var state = ScanState(environment: environment)
        // Without Full Disk Access, folders macOS guards with a permission prompt are never opened (see ScanState).
        state.canOpenGuarded = report.fullDiskAccess == true
        state.running = await runningBundleIDs()
        state.installed = installedApps()

        let phases: [(String, (inout ScanState) async -> CleanScanUpdate)] = [
            ("Developer files", { await $0.developer() }),
            ("Caches and logs", { $0.cachesAndLogs() }),
            ("Trash and installers", { $0.trashAndInstallers() }),
            ("Unused apps and leftovers", { $0.apps() }),
            ("Backups and mail", { await $0.backups() }),
            ("Containers and models", { await $0.containersAndModels() }),
            ("Your files", { $0.homeFolder() }),
        ]
        for (name, phase) in phases {
            if Task.isCancelled { break }
            await update(CleanScanUpdate(phase: name))
            var result = await phase(&state)
            result.skipped += state.takeUnanswered()
            result.items = result.items.filter { $0.sizeBytes > 0 || $0.method == .simulatorRuntime }.map { state.settingBlockApart($0) }
            report.items += result.items
            report.skipped += result.skipped
            report.notes += result.notes
            await update(result)
        }
        report.isScanning = false
        report.phase = nil
        report.finishedAt = environment.now()
        if Task.isCancelled { report.notes.append("The scan was stopped before it finished.") }
        return report
    }

    private func runningBundleIDs() async -> Set<String> {
        guard let output = try? await environment.runner.run("/bin/ps", ["-axo", "comm="]) else { return [] }
        return RunningApps.bundleIDs(fromProcessList: output.stdout)
    }

    /// Every app in the app folders, by bundle id.
    private func installedApps() -> [String: InstalledApp] {
        var apps: [String: InstalledApp] = [:]
        for folder in environment.applicationFolders + environment.systemApplicationFolders {
            for name in FileSizer.children(folder) ?? [] where name.hasSuffix(".app") {
                let path = (folder as NSString).appendingPathComponent(name)
                guard let id = AppBundle.bundleID(at: path) else { continue }
                let system = environment.systemApplicationFolders.contains(folder)
                if apps[id] == nil || apps[id]?.isSystemFolder == true {
                    apps[id] = InstalledApp(bundleID: id, name: AppBundle.name(at: path), path: path, isSystemFolder: system)
                }
            }
        }
        return apps
    }
}

struct InstalledApp: Sendable {
    let bundleID: String
    let name: String
    let path: String
    let isSystemFolder: Bool
}

/// The scan's working state: settings, what is installed and running, and the paths already claimed.
struct ScanState {
    let environment: CleanEnvironment
    var running: Set<String> = []
    var installed: [String: InstalledApp] = [:]
    var claimed = Set<String>()
    /// Full Disk Access: Downloads, Desktop, Documents, Mail and backups may be opened without a prompt.
    var canOpenGuarded = false
    /// What this account can't remove, by the path that was measured.
    private var blocks: [String: CleanBlock] = [:]
    /// Folders that did not answer in time since the last phase handed its results over.
    private var unanswered: [CleanSkip] = []
    private let fm = FileManager.default

    init(environment: CleanEnvironment) {
        self.environment = environment
    }

    var settings: CleanSettings { environment.settings }
    var home: String { environment.home }
    func path(_ relative: String) -> String { environment.path(relative) }
    func daysAgo(_ days: Int) -> Date { environment.now().addingTimeInterval(-Double(days) * 86_400) }

    mutating func claim(_ path: String) -> Bool { claimed.insert((path as NSString).standardizingPath).inserted }
    func isClaimed(_ path: String) -> Bool { Self.isClaimed(path, in: claimed) }

    static func isClaimed(_ path: String, in claimed: Set<String>) -> Bool {
        let standard = (path as NSString).standardizingPath
        return claimed.contains { standard == $0 || standard.hasPrefix($0 + "/") }
    }

    func appName(for bundleID: String) -> String? { installed[bundleID]?.name }

    /// The size of a file or folder, within the scan's time limit per folder. A folder macOS does not answer for
    /// (a privacy prompt nobody answers, a cloud or network folder) counts as empty and is listed as skipped, so one
    /// folder can never hold up the whole scan.
    mutating func sized(_ path: String) -> FileMeasure {
        let environment = self.environment
        if let measure = Bounded.run(idleLimit: settings.folderTimeLimit, { flag in environment.measure(path, flag) }) {
            if let block = measure.block { blocks[path] = block }
            return measure
        }
        if !Task.isCancelled {
            unanswered.append(CleanSkip(title: CleanPaths.display(path, home: home), path: path, reason: .noAnswer))
        }
        return FileMeasure()
    }

    /// Splits off what this account can't remove, so it is neither ticked nor promised as free space.
    func settingBlockApart(_ item: CleanItem) -> CleanItem {
        guard let path = item.path else { return item }
        switch item.method {
        case .delete, .deleteContents, .emptyTrash:
            // A few stray files are not worth ticking on their own.
            return blocks[path].map { item.setting($0, minimum: min(settings.minimumItemBytes, item.sizeBytes)) } ?? item
        case .trash:
            // Moving takes the whole thing, whatever is inside.
            return FileSizer.moveBlock(path).map { item.whollyBlocked($0, bytes: item.sizeBytes) } ?? item
        case .simulatorDevice, .simulatorRuntime, .openPeek, .infoOnly:
            return item
        }
    }

    mutating func takeUnanswered() -> [CleanSkip] {
        defer { unanswered = [] }
        return unanswered
    }

    func runningNote(_ bundleID: String?) -> String? {
        guard let bundleID, running.contains(bundleID) else { return nil }
        return "\(appName(for: bundleID) ?? bundleID) is open. Quit it first for the best result."
    }

    /// A known location as an item, if it exists and is big enough.
    mutating func item(for location: KnownLocation) -> CleanItem? {
        guard let found = location.paths.map(path).first(where: { fm.fileExists(atPath: $0) }),
              !FileSizer.isSymbolicLink(found), claim(found) else { return nil }
        let measure = sized(found)
        guard measure.bytes >= settings.minimumItemBytes else { return nil }
        let note = runningNote(location.app)
        return CleanItem(category: location.category, rule: location.rule, title: location.title, detail: location.detail,
                         path: found, sizeBytes: measure.bytes, fileCount: measure.files, modified: measure.newest,
                         safety: location.safety, method: location.method, isSelectedByDefault: location.selected && note == nil,
                         note: note)
    }

    // MARK: Developer

    mutating func developer() async -> CleanScanUpdate {
        var update = CleanScanUpdate(phase: "Developer files")
        for location in CleanRules.developer {
            if Task.isCancelled { return update }
            if let item = item(for: location) { update.items.append(item) }
        }
        update.items += deviceSupport()
        update.items += await simulators()
        return update
    }

    /// One item per OS version Xcode copied from a device; the newest of each platform stays unticked.
    mutating func deviceSupport() -> [CleanItem] {
        var items: [CleanItem] = []
        for folder in CleanRules.deviceSupportFolders {
            let root = path("Library/Developer/Xcode/\(folder)")
            let versions = (FileSizer.children(root) ?? []).filter { !$0.hasPrefix(".") }
                .map { (name: $0, path: (root as NSString).appendingPathComponent($0)) }
                .map { (name: $0.name, path: $0.path, modified: FileSizer.modified($0.path) ?? .distantPast) }
                .sorted { $0.modified > $1.modified }
            let platform = folder.replacingOccurrences(of: " DeviceSupport", with: "")
            for (index, version) in versions.enumerated() where claim(version.path) {
                let measure = sized(version.path)
                guard measure.bytes >= settings.minimumItemBytes else { continue }
                let newest = index == 0
                items.append(CleanItem(category: .developer, rule: "xcode.deviceSupport", title: "\(platform) \(version.name) device support",
                                       detail: "Symbols Xcode copied from a device running this version. Xcode copies them again when you connect such a device.",
                                       path: version.path, sizeBytes: measure.bytes, fileCount: measure.files, modified: version.modified,
                                       safety: .safe, method: .delete, isSelectedByDefault: !newest,
                                       note: newest ? "The newest version you used. Kept unticked." : nil))
            }
        }
        return items
    }

    /// Simulators Xcode can no longer run, and simulator runtimes not used for a long time.
    mutating func simulators() async -> [CleanItem] {
        let devicesRoot = path("Library/Developer/CoreSimulator/Devices")
        guard FileSizer.isDirectory(devicesRoot) || fm.fileExists(atPath: "/Library/Developer/CoreSimulator"),
              let select = try? await environment.runner.run("/usr/bin/xcode-select", ["-p"]), select.status == 0,
              fm.fileExists(atPath: select.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) else { return [] }
        var items: [CleanItem] = []
        var inUse = Set<String>()
        if let output = try? await environment.runner.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"]), output.status == 0 {
            inUse = SimulatorParsing.runtimesInUse(output.stdout)
            for device in SimulatorParsing.unavailableDevices(output.stdout) {
                let devicePath = (devicesRoot as NSString).appendingPathComponent(device.udid)
                guard claim(devicePath) else { continue }
                let measure = sized(devicePath)
                items.append(CleanItem(category: .developer, rule: "simulator.unavailable", title: "\(device.name) simulator (unavailable)",
                                       detail: device.reason.map { "Xcode can no longer run it: \($0)" } ?? "Its runtime is no longer installed, so Xcode can't run it.",
                                       path: devicePath, sizeBytes: measure.bytes, fileCount: measure.files, modified: measure.newest,
                                       safety: .safe, method: .simulatorDevice, target: device.udid, isSelectedByDefault: true))
            }
        }
        if let output = try? await environment.runner.run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"]), output.status == 0 {
            let cutoff = daysAgo(settings.oldAfterDays)
            // A runtime with simulators on it is kept unless it has not been used for a long time.
            for runtime in SimulatorParsing.runtimes(output.stdout) where runtime.deletable {
                let unused = runtime.lastUsed.map { $0 < cutoff } ?? !inUse.contains(runtime.runtimeIdentifier)
                guard unused else { continue }
                items.append(CleanItem(category: .developer, rule: "simulator.runtime", title: "\(runtime.platform) \(runtime.version) simulator runtime",
                                       detail: "A simulator runtime Xcode downloaded. Download it again in Xcode ▸ Settings ▸ Components.",
                                       path: nil, sizeBytes: runtime.sizeBytes, lastUsed: runtime.lastUsed, safety: .review,
                                       method: .simulatorRuntime, target: runtime.identifier,
                                       note: runtime.lastUsed == nil ? "No simulator uses it." : nil))
            }
        }
        return items
    }

    // MARK: Caches and logs

    mutating func cachesAndLogs() -> CleanScanUpdate {
        var update = CleanScanUpdate(phase: "Caches and logs")
        let caches = path("Library/Caches")
        for name in (FileSizer.children(caches) ?? []).sorted() where !name.hasPrefix(".") && !CleanRules.protectedCaches.contains(name) {
            if Task.isCancelled { return update }
            let folder = (caches as NSString).appendingPathComponent(name)
            guard FileSizer.isDirectory(folder), !FileSizer.isSymbolicLink(folder), !isClaimed(folder), claim(folder) else { continue }
            let measure = sized(folder)
            guard measure.bytes >= settings.minimumItemBytes else { continue }
            let bundleID = CleanRules.looksLikeBundleID(name) ? name : nil
            let note = runningNote(bundleID)
            let title = bundleID.flatMap(appName(for:)).map { "\($0) cache" } ?? "\(name) cache"
            update.items.append(CleanItem(category: .cachesAndLogs, rule: "cache.app", title: title,
                                          detail: "Files the app stored to work faster. It rebuilds them when needed.",
                                          path: folder, sizeBytes: measure.bytes, fileCount: measure.files, modified: measure.newest,
                                          safety: .safe, method: .deleteContents, isSelectedByDefault: note == nil, note: note))
        }
        let logs = path("Library/Logs")
        let reports = (logs as NSString).appendingPathComponent("DiagnosticReports")
        if claim(reports) {
            let measure = sized(reports)
            if measure.bytes >= settings.minimumItemBytes {
                update.items.append(CleanItem(category: .cachesAndLogs, rule: "logs.crashReports", title: "Crash reports",
                                              detail: "Reports macOS wrote when apps crashed. Only useful when sending them to a developer.",
                                              path: reports, sizeBytes: measure.bytes, fileCount: measure.files, modified: measure.newest,
                                              safety: .safe, method: .deleteContents, isSelectedByDefault: true))
            }
        }
        for name in (FileSizer.children(logs) ?? []).sorted() where !name.hasPrefix(".") {
            let entry = (logs as NSString).appendingPathComponent(name)
            guard !FileSizer.isSymbolicLink(entry), !isClaimed(entry), claim(entry) else { continue }
            let measure = sized(entry)
            guard measure.bytes >= settings.minimumItemBytes else { continue }
            let folder = FileSizer.isDirectory(entry)
            update.items.append(CleanItem(category: .cachesAndLogs, rule: "logs.app", title: "\(name) logs",
                                          detail: "Logs an app or tool wrote. Only needed when troubleshooting it.",
                                          path: entry, sizeBytes: measure.bytes, fileCount: measure.files, modified: measure.newest,
                                          safety: .safe, method: folder ? .deleteContents : .delete, isSelectedByDefault: true))
        }
        return update
    }

    // MARK: Trash and installers

    mutating func trashAndInstallers() -> CleanScanUpdate {
        var update = CleanScanUpdate(phase: "Trash and installers")
        let trash = path(".Trash")
        if FileSizer.isProtected(trash) {
            update.skipped.append(CleanSkip(title: "Trash", path: trash, reason: .needsFullDiskAccess))
        } else if let children = FileSizer.children(trash), children.contains(where: { $0 != ".DS_Store" }), claim(trash) {
            let measure = sized(trash)
            let count = children.filter { $0 != ".DS_Store" }.count
            update.items.append(CleanItem(category: .trashAndInstallers, rule: "trash", title: "Items in the Trash (\(count))",
                                          detail: "Emptying the Trash deletes them for good.", path: trash, sizeBytes: measure.bytes,
                                          fileCount: measure.files, modified: measure.newest, safety: .review, method: .emptyTrash))
        }
        let downloads = path("Downloads")
        if !canOpenGuarded {
            // Even looking inside Downloads sets off macOS's permission prompt; without Full Disk Access it is left alone.
            update.skipped.append(CleanSkip(title: "Downloads", path: downloads, reason: .needsFullDiskAccess))
        } else if FileSizer.isProtected(downloads) {
            update.skipped.append(CleanSkip(title: "Downloads", path: downloads, reason: .notPermitted))
        } else {
            let cutoff = daysAgo(settings.staleProjectDays)
            for name in (FileSizer.children(downloads) ?? []).sorted() {
                let ext = (name as NSString).pathExtension.lowercased()
                guard CleanRules.installerExtensions.contains(ext) else { continue }
                let file = (downloads as NSString).appendingPathComponent(name)
                guard !FileSizer.isSymbolicLink(file), claim(file) else { continue }
                let measure = sized(file)
                guard measure.bytes > 0 else { continue }
                let modified = FileSizer.modified(file)
                update.items.append(CleanItem(category: .trashAndInstallers, rule: "downloads.installer", title: name,
                                              detail: "An installer in Downloads. Once the app is installed it is no longer needed.",
                                              path: file, sizeBytes: measure.bytes, fileCount: 1, lastUsed: environment.lastUsed(file),
                                              modified: modified, safety: .review, method: .trash,
                                              isSelectedByDefault: (modified ?? .distantFuture) < cutoff))
            }
        }
        return update
    }

    // MARK: Apps and leftovers

    mutating func apps() -> CleanScanUpdate {
        var update = CleanScanUpdate(phase: "Unused apps and leftovers")
        let cutoff = daysAgo(settings.oldAfterDays)
        let me = getuid()
        for app in installed.values.sorted(by: { $0.name < $1.name }) where !app.isSystemFolder && !CleanRules.isSystemBundleID(app.bundleID) {
            if Task.isCancelled { return update }
            guard let lastUsed = environment.lastUsed(app.path), lastUsed < cutoff, !running.contains(app.bundleID), claim(app.path) else { continue }
            let related = relatedFiles(of: app).filter { claim($0) }
            var measure = sized(app.path)
            for path in related { measure.add(sized(path)) }
            let attributes = try? fm.attributesOfItem(atPath: app.path)
            let owner = (attributes?[.ownerAccountID] as? NSNumber)?.uint32Value
            let parent = (app.path as NSString).deletingLastPathComponent
            let removable = owner == me && fm.isWritableFile(atPath: parent)
            let fileNote = related.isEmpty ? "" : " Its \(related.count == 1 ? "support file goes" : "\(related.count) support files go") with it."
            update.items.append(CleanItem(category: .apps, rule: "app.unused", title: app.name,
                                          detail: "Not opened in over \(settings.oldAfterDays / 30) months.\(fileNote)",
                                          path: app.path, relatedPaths: removable ? related : [], sizeBytes: measure.bytes,
                                          fileCount: measure.files, lastUsed: lastUsed, modified: measure.newest, safety: .review,
                                          method: removable ? .trash : .infoOnly,
                                          note: removable ? nil : "Installed for all users. Drag it to the Trash in Finder, which asks for an administrator password."))
        }
        update.items += leftovers()
        return update
    }

    /// An app's own files in the Library (never its caches, which Caches lists, and never other apps' data).
    func relatedFiles(of app: InstalledApp) -> [String] {
        let id = app.bundleID
        let candidates = [
            "Library/Application Support/\(id)", "Library/Application Support/\(app.name)", "Library/Preferences/\(id).plist",
            "Library/Saved Application State/\(id).savedState", "Library/HTTPStorages/\(id)", "Library/WebKit/\(id)",
        ].map(path)
        return candidates.filter { fm.fileExists(atPath: $0) && !FileSizer.isSymbolicLink($0) && !isClaimed($0) }
    }

    /// Files named after an app that is no longer installed, one item per app.
    mutating func leftovers() -> [CleanItem] {
        let recent = daysAgo(settings.staleProjectDays)
        var found: [String: [String]] = [:]
        for folder in CleanRules.leftoverFolders.map(path) {
            for name in FileSizer.children(folder) ?? [] {
                guard let id = CleanRules.bundleID(fromLibraryName: name), !CleanRules.isSystemBundleID(id),
                      installed[id] == nil else { continue }
                let entry = (folder as NSString).appendingPathComponent(name)
                guard !FileSizer.isSymbolicLink(entry), !isClaimed(entry) else { continue }
                found[id, default: []].append(entry)
            }
        }
        var items: [CleanItem] = []
        for (id, paths) in found.sorted(by: { $0.key < $1.key }) {
            // Launch Services knows apps outside the app folders; recently touched files belong to something alive.
            guard !environment.isAppInstalled(id) else { continue }
            var measure = FileMeasure()
            for path in paths { measure.add(sized(path)) }
            guard (measure.newest ?? .distantFuture) < recent, measure.bytes >= settings.minimumItemBytes / 10 else { continue }
            let owned = paths.filter { claim($0) }
            guard let first = owned.first else { continue }
            items.append(CleanItem(category: .apps, rule: "app.leftovers", title: "\(id) leftovers",
                                   detail: "Settings and support files of an app that is no longer installed (\(owned.count) \(owned.count == 1 ? "item" : "items")).",
                                   path: first, relatedPaths: Array(owned.dropFirst()), sizeBytes: measure.bytes, fileCount: measure.files,
                                   modified: measure.newest, safety: .review, method: .trash))
        }
        return items
    }

    // MARK: Backups and mail

    mutating func backups() async -> CleanScanUpdate {
        var update = CleanScanUpdate(phase: "Backups and mail")
        let backups = path("Library/Application Support/MobileSync/Backup")
        if !canOpenGuarded || FileSizer.isProtected(backups) {
            update.skipped.append(CleanSkip(title: "iPhone and iPad backups", path: backups, reason: .needsFullDiskAccess))
        } else {
            for name in (FileSizer.children(backups) ?? []).sorted() where !name.hasPrefix(".") {
                let folder = (backups as NSString).appendingPathComponent(name)
                guard FileSizer.isDirectory(folder), !FileSizer.isSymbolicLink(folder), claim(folder) else { continue }
                let info = (FileManager.default.contents(atPath: (folder as NSString).appendingPathComponent("Info.plist")))
                    .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
                let device = info?["Device Name"] as? String ?? "Device"
                let date = info?["Last Backup Date"] as? Date
                let measure = sized(folder)
                update.items.append(CleanItem(category: .backups, rule: "backup.ios", title: "\(device) backup",
                                              detail: "A local backup made by Finder. Keep your latest one unless the device also backs up to iCloud.",
                                              path: folder, sizeBytes: measure.bytes, fileCount: measure.files, modified: date ?? measure.newest,
                                              safety: .review, method: .trash))
            }
        }
        let mail = path("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")
        // Another app's container: opening it without Full Disk Access asks for permission to read its data.
        if !canOpenGuarded || FileSizer.isProtected(mail) {
            update.skipped.append(CleanSkip(title: "Mail attachments", path: mail, reason: .needsFullDiskAccess))
        } else if fm.fileExists(atPath: mail), claim(mail) {
            let measure = sized(mail)
            if measure.bytes >= settings.minimumItemBytes {
                update.items.append(CleanItem(category: .backups, rule: "mail.downloads", title: "Opened Mail attachments",
                                              detail: "Copies Mail saved when you opened attachments. The originals stay in your messages.",
                                              path: mail, sizeBytes: measure.bytes, fileCount: measure.files, modified: measure.newest,
                                              safety: .safe, method: .deleteContents, isSelectedByDefault: true,
                                              note: runningNote("com.apple.mail")))
            }
        }
        if let output = try? await environment.runner.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]), output.status == 0 {
            let count = output.stdout.split(separator: "\n").filter { $0.contains("com.apple.TimeMachine") }.count
            if count > 0 {
                update.notes.append("\(count) Time Machine local snapshot\(count == 1 ? "" : "s"). macOS deletes them by itself when it needs the space; it counts them as purgeable.")
            }
        }
        return update
    }

    // MARK: Containers and models

    mutating func containersAndModels() async -> CleanScanUpdate {
        var update = CleanScanUpdate(phase: "Containers and models")
        let dockers = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker",
                       path(".orbstack/bin/docker")]
        if let docker = dockers.first(where: { fm.isExecutableFile(atPath: $0) }),
           let output = try? await environment.runner.run(docker, ["system", "df", "--format", "{{json .}}"]), output.status == 0 {
            let usage = DockerParsing.diskUsage(output.stdout)
            if usage.total > 0 {
                update.items.append(CleanItem(category: .containersAndModels, rule: "docker", title: "Docker images, containers and volumes",
                                              detail: "\(CleanBytes.text(usage.reclaimable)) is reclaimable: unused images, stopped containers and build cache. Remove them in ContainerPeek.",
                                              path: nil, sizeBytes: usage.total, safety: .review, method: .openPeek, target: "containerpeek"))
            }
        }
        let models: [(String, String, [String])] = [("ollama", "Ollama models", [".ollama/models"]),
                                                     ("lmstudio", "LM Studio models", [".lmstudio/models", ".cache/lm-studio/models"])]
        for (rule, title, paths) in models {
            guard let found = paths.map(path).first(where: { fm.fileExists(atPath: $0) }), claim(found) else { continue }
            let measure = sized(found)
            guard measure.bytes >= settings.minimumItemBytes else { continue }
            update.items.append(CleanItem(category: .containersAndModels, rule: "models.\(rule)", title: title,
                                          detail: "Downloaded models. Delete the ones you no longer use in ModelPeek.",
                                          path: found, sizeBytes: measure.bytes, fileCount: measure.files, modified: measure.newest,
                                          safety: .review, method: .openPeek, target: "modelpeek"))
        }
        return update
    }

    // MARK: Home folder

    /// One walk of the home folder (not Library): large files, duplicate candidates and project folders.
    mutating func homeFolder() -> CleanScanUpdate {
        var update = CleanScanUpdate(phase: "Your files")
        guard settings.scanHomeFolder else { return update }
        var walk = HomeWalk(home: home, settings: settings)
        let claimedNow = claimed
        walk.run(isClaimed: { ScanState.isClaimed($0, in: claimedNow) }, canOpenGuarded: canOpenGuarded, skipped: &update.skipped)
        update.items += projectItems(walk.projects)
        update.items += largeFileItems(walk.large)
        update.items += DuplicateFinder.items(candidates: walk.duplicateCandidates.filter { !isClaimed($0.path) }, home: home)
        if walk.stoppedEarly { update.notes.append("The home folder has more files than one scan reads; the largest found so far are listed.") }
        return update
    }

    mutating func projectItems(_ projects: [HomeWalk.Project]) -> [CleanItem] {
        let cutoff = daysAgo(settings.staleProjectDays)
        var items: [CleanItem] = []
        for project in projects where claim(project.path) {
            let measure = sized(project.path)
            guard measure.bytes >= settings.minimumItemBytes else { continue }
            let manifestDate = FileSizer.modified((project.projectPath as NSString).appendingPathComponent(project.kind.manifest))
            let lastTouched = [manifestDate, FileSizer.modified(project.path)].compactMap { $0 }.max()
            let stale = (lastTouched ?? .distantFuture) < cutoff
            let projectName = (project.projectPath as NSString).lastPathComponent
            items.append(CleanItem(category: .developer, rule: project.kind.rule, title: "\(projectName)/\(project.kind.folder)",
                                   detail: project.kind.detail, path: project.path, sizeBytes: measure.bytes, fileCount: measure.files,
                                   modified: lastTouched, safety: .safe, method: .delete, isSelectedByDefault: stale,
                                   note: stale ? nil : "Worked on in the last \(settings.staleProjectDays) days."))
        }
        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    func largeFileItems(_ files: [HomeWalk.File]) -> [CleanItem] {
        let cutoff = daysAgo(settings.oldAfterDays)
        return files.filter { !isClaimed($0.path) }.sorted { $0.bytes > $1.bytes }.prefix(200).map { file in
            let lastUsed = environment.lastUsed(file.path)
            let old = (lastUsed ?? file.modified ?? .distantFuture) < cutoff
            let folder = CleanPaths.display((file.path as NSString).deletingLastPathComponent, home: home)
            return CleanItem(category: .largeFiles, rule: "file.large", title: (file.path as NSString).lastPathComponent,
                             detail: "In \(folder).", path: file.path, sizeBytes: file.bytes, fileCount: 1, lastUsed: lastUsed,
                             modified: file.modified, safety: .personal, method: .trash,
                             note: old ? "Not opened in over \(settings.oldAfterDays / 30) months." : nil)
        }
    }
}

/// Paths as people read them: `~/Movies` instead of `/Users/me/Movies`.
public enum CleanPaths {
    public static func display(_ path: String, home: String) -> String {
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
