#if os(macOS)
import Foundation
import UpdatePeekKit
import PrivilegedOpsKit

/// Observable state for UpdatePeek. The macOS version, what macOS's own record says about updates, and "are Homebrew and
/// npm installed?" are cheap local reads. Everything else runs only when the user presses a button: Check (asks Apple's
/// update servers, Homebrew, and npm's registry), Update and Update All, and macOS's Install. Checks are cancelled when
/// the screen is left; an update that has started is not, so it is never interrupted halfway. Updates that need
/// administrator rights go through macOS's own password dialog, only while Settings ▸ Updates allows it.
@MainActor
final class UpdateStore: ObservableObject {
    @Published private(set) var operatingSystem: OperatingSystemInfo
    @Published private(set) var macOS: MacOSUpdateState
    @Published private(set) var homebrew: PackageCheckState
    @Published private(set) var npm: PackageCheckState
    /// What is being updated right now (`OutdatedPackage.id`, `MacOSUpdate.id` or `allMacOSID`), if anything.
    @Published private(set) var updating: String?
    /// Packages waiting their turn in Update All.
    @Published private(set) var queued: [String] = []
    /// How each package's last update ended, shown on its row until the list is checked again.
    @Published private(set) var results: [String: Banner] = [:]
    @Published private(set) var npmNotice: Banner?
    @Published private(set) var homebrewNotice: Banner?
    @Published private(set) var macOSNotice: Banner?
    /// Copyable `sudo` commands for packages npm refused to update for lack of permission, by `OutdatedPackage.id`.
    /// MacPeek never runs them. Cleared when npm is checked again.
    @Published private(set) var sudoCommands: [String: String] = [:]

    private let service: UpdateStatusService
    private let upgrader: HomebrewUpgrading
    private let settings: AppSettings
    private var work: Task<Void, Never>?
    private var macOSTask: Task<Void, Never>?
    private var homebrewTask: Task<Void, Never>?
    private var npmTask: Task<Void, Never>?
    private var isVisible = false

    init(service: UpdateStatusService, settings: AppSettings, upgrader: HomebrewUpgrading = BrewUpgrader()) {
        self.service = service
        self.settings = settings
        self.upgrader = upgrader
        self.operatingSystem = service.operatingSystem()
        self.macOS = service.initialMacOSState()
        self.homebrew = service.initialHomebrewState()
        self.npm = service.initialNpmState()
    }

    /// Re-reads the local facts when the screen opens, keeping a finished or running result.
    func reload() {
        isVisible = true
        operatingSystem = service.operatingSystem()
        if !Self.keepsResult(macOS) { macOS = service.initialMacOSState() }
        if !Self.keepsResult(homebrew) { homebrew = service.initialHomebrewState() }
        if !Self.keepsResult(npm) { npm = service.initialNpmState() }
    }

    /// Everything shown on the launcher: the version, plus how many updates macOS has reported.
    var launcherSummary: String {
        if case .known(let report) = macOS, !report.updates.isEmpty {
            return "\(operatingSystem.displayString) · \(report.updates.count) update\(report.updates.count == 1 ? "" : "s") found"
        }
        return operatingSystem.displayString
    }

    private static func keepsResult(_ state: PackageCheckState) -> Bool {
        switch state {
        case .checked, .checking: return true
        default: return false
        }
    }

    private static func keepsResult(_ state: MacOSUpdateState) -> Bool {
        switch state {
        case .known, .checking: return true
        default: return false
        }
    }

    func checkMacOS() {
        if case .checking = macOS { return }
        if updating == nil { macOSNotice = macOSNotice?.kind == .success ? macOSNotice : nil }
        macOSTask?.cancel()
        macOS = .checking
        macOSTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.service.checkMacOS()
            guard !Task.isCancelled else { return }
            self.macOS = result
            if case .failed = result { Log.updatePeek.error("macOS update check failed") }
        }
    }

    func checkHomebrew(keepingNotice: Bool = false) {
        if case .checking = homebrew { return }
        homebrewTask?.cancel()
        if !keepingNotice { homebrewNotice = nil }
        if !keepingNotice { results = results.filter { $0.key.hasPrefix("npm:") } }
        homebrew = .checking
        homebrewTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.service.checkHomebrew()
            guard !Task.isCancelled else { return }
            self.homebrew = result
            if case .failed = result { Log.updatePeek.error("homebrew check failed") }
        }
    }

    func checkNpm(keepingNotice: Bool = false) {
        if case .checking = npm { return }
        npmTask?.cancel()
        if !keepingNotice { npmNotice = nil }
        if !keepingNotice { results = results.filter { !$0.key.hasPrefix("npm:") } }
        sudoCommands = [:]
        npm = .checking
        npmTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.service.checkNpm()
            guard !Task.isCancelled else { return }
            self.npm = result
            if case .failed = result { Log.updatePeek.error("npm check failed") }
        }
    }

    /// Whether UpdatePeek may use administrator rights (Settings ▸ Updates), each time through macOS's password dialog.
    var allowsAdministrator: Bool { settings.updatePeekAdminInstalls }

    /// Whether an update of any kind is running or waiting (one at a time).
    var isUpdating: Bool { updating != nil || !queued.isEmpty }

    /// Updates one package. Homebrew packages run `brew upgrade` as you; a cask whose installer asks for a password then
    /// goes to macOS's password dialog, if Settings allows it. npm packages run `npm install -g` as you (the view asks first).
    func update(_ package: OutdatedPackage) {
        guard !isUpdating else { return }
        queued = [package.id]
        work = Task { [weak self] in
            await self?.run([package])
        }
    }

    /// Updates every outdated package in one list, one after another. Stops nothing on a failure: each row says how it ended.
    func updateAll(_ kind: PackageGroup) {
        guard !isUpdating else { return }
        let packages = kind == .homebrew ? Self.packages(homebrew) : Self.packages(npm)
        guard !packages.isEmpty else { return }
        queued = packages.map(\.id)
        work = Task { [weak self] in
            await self?.run(packages)
        }
    }

    enum PackageGroup { case homebrew, npm }

    private func run(_ packages: [OutdatedPackage]) async {
        var updated = 0, failed: [String] = []
        for package in packages {
            guard !Task.isCancelled else { break }
            queued.removeAll { $0 == package.id }
            updating = package.id
            results[package.id] = nil
            let result = await perform(package)
            results[package.id] = result
            updating = nil
            if result.kind == .success { updated += 1 } else { failed.append(package.name) }
        }
        queued = []
        let group: PackageGroup = packages.first?.kind == .npm ? .npm : .homebrew
        if packages.count > 1 {
            let text = failed.isEmpty
                ? "Updated \(updated) package\(updated == 1 ? "" : "s")."
                : "Updated \(updated) of \(packages.count). Not updated: \(failed.joined(separator: ", "))."
            setNotice(Banner(kind: failed.isEmpty ? .success : .error, text: text), for: group)
        }
        if updated > 0 { recheck(group) }
    }

    private func perform(_ package: OutdatedPackage) async -> Banner {
        let known = package.kind == .npm ? Self.packages(npm) : Self.packages(homebrew)
        guard known.contains(package) else { return Banner(kind: .error, text: "Check again first.") }
        if package.kind == .npm {
            switch await service.updateNpmPackage(package, among: known) {
            case .installed: return Banner(kind: .success, text: "Updated to \(package.currentVersion).")
            case .failed(let message): return Banner(kind: .error, text: message)
            case .needsAdministrator(let command):
                sudoCommands[package.id] = command
                return Banner(kind: .error, text: allowsAdministrator
                    ? "npm needs administrator rights for this package. Use Update as Administrator…, or copy the command."
                    : NpmGlobalInstaller.permissionMessage)
            }
        }
        switch await upgrader.upgrade(package) {
        case .upgraded: return Banner(kind: .success, text: "Updated to \(package.currentVersion).")
        case .failed(let message): return Banner(kind: .error, text: message)
        case .needsPassword:
            guard allowsAdministrator, let task = AdminUpdates.task(for: package, among: known) else {
                return Banner(kind: .error, text: "Its installer needs your password. Turn on “Install updates that need your password” in Settings ▸ Updates, or run brew upgrade --cask \(package.name) in Terminal.")
            }
            return Self.banner(await AdminUpdates.run(task), success: "Updated to \(package.currentVersion).")
        }
    }

    /// An npm package npm refused for lack of permission, with administrator rights (the view asks first, and macOS asks
    /// for the password).
    func updateAsAdministrator(_ package: OutdatedPackage) {
        guard !isUpdating, allowsAdministrator, let task = AdminUpdates.task(for: package, among: Self.packages(npm)) else { return }
        updating = package.id
        results[package.id] = nil
        work = Task { [weak self] in
            let result = await AdminUpdates.run(task)
            guard let self else { return }
            self.updating = nil
            self.results[package.id] = Self.banner(result, success: "Updated to \(package.currentVersion) as administrator.")
            if result.ok {
                self.sudoCommands[package.id] = nil
                self.recheck(.npm)
            }
        }
    }

    /// Installs one macOS update (by the label softwareupdate listed), or every recommended one with `nil`. Administrator
    /// rights, through macOS's password dialog; the view asks first.
    func installMacOS(_ update: MacOSUpdate?) {
        guard !isUpdating, allowsAdministrator else { return }
        let task: AdminTask
        if let update {
            guard let found = MacOSInstall.task(for: update) else { return }
            task = found
        } else {
            task = MacOSInstall.allRecommended
        }
        let id = update?.id ?? Self.allMacOSID
        updating = id
        macOSNotice = nil
        work = Task { [weak self] in
            let result = await AdminUpdates.run(task)
            guard let self else { return }
            self.updating = nil
            self.macOSNotice = Self.banner(result, success: result.message)
            if result.ok, self.isVisible { self.checkMacOS() }
        }
    }

    static let allMacOSID = "macOS:all"

    private static func banner(_ result: AdminResult, success: String) -> Banner {
        result.ok ? Banner(kind: .success, text: success) : Banner(kind: .error, text: result.message)
    }

    private func recheck(_ group: PackageGroup) {
        switch group {
        case .npm: if isVisible { checkNpm(keepingNotice: true) } else { npm = service.initialNpmState() }
        case .homebrew: if isVisible { checkHomebrew(keepingNotice: true) } else { homebrew = service.initialHomebrewState() }
        }
    }

    private func setNotice(_ banner: Banner?, for group: PackageGroup) {
        if group == .npm { npmNotice = banner } else { homebrewNotice = banner }
    }

    static func packages(_ state: PackageCheckState) -> [OutdatedPackage] {
        if case .checked(let report) = state { return report.packages }
        return []
    }

    /// Everything known to be out of date now: for the summary at the top.
    var outdatedCount: Int {
        var count = Self.packages(homebrew).count + Self.packages(npm).count
        if case .known(let report) = macOS { count += report.updates.count }
        return count
    }

    /// Asks macOS, Homebrew and npm at once.
    func checkAll() {
        checkMacOS()
        if homebrew != .notInstalled { checkHomebrew() }
        if npm != .notInstalled { checkNpm() }
    }

    func cancel() {
        isVisible = false
        macOSTask?.cancel(); macOSTask = nil
        homebrewTask?.cancel(); homebrewTask = nil
        npmTask?.cancel(); npmTask = nil
        if case .checking = macOS { macOS = service.initialMacOSState() }
        if case .checking = homebrew { homebrew = service.initialHomebrewState() }
        if case .checking = npm { npm = service.initialNpmState() }
    }
}
#endif
