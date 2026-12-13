import Foundation

/// Everything UpdatePeek knows about one Mac, in one answer: what MacPeek Remote's UpdatePeek shows and the fleet's
/// Updates page adds up. Each source keeps its last result while a new check runs (`isChecking`), so the console never
/// blanks a list it already had.
public struct UpdatesSnapshot: Equatable, Codable, Sendable {
    public var operatingSystem: OperatingSystemInfo
    public var macOS: MacOSUpdateState
    public var homebrew: PackageCheckState
    public var npm: PackageCheckState
    /// When the last full check finished. Nil until one has.
    public var checkedAt: Date?
    /// A check is running now; ask again in a few seconds.
    public var isChecking: Bool

    public init(operatingSystem: OperatingSystemInfo, macOS: MacOSUpdateState, homebrew: PackageCheckState,
                npm: PackageCheckState, checkedAt: Date? = nil, isChecking: Bool = false) {
        self.operatingSystem = operatingSystem
        self.macOS = macOS
        self.homebrew = homebrew
        self.npm = npm
        self.checkedAt = checkedAt
        self.isChecking = isChecking
    }

    public var macOSUpdates: [MacOSUpdate] {
        if case .known(let report) = macOS { return report.updates }
        return []
    }

    public var homebrewPackages: [OutdatedPackage] { Self.packages(homebrew) }
    public var npmPackages: [OutdatedPackage] { Self.packages(npm) }

    /// Every update known now, macOS's included.
    public var count: Int { macOSUpdates.count + homebrewPackages.count + npmPackages.count }

    static func packages(_ state: PackageCheckState) -> [OutdatedPackage] {
        if case .checked(let report) = state { return report.packages }
        return []
    }
}

/// The body of `updates.snapshot`.
public struct UpdatesRequest: Equatable, Codable, Sendable {
    /// Check again now instead of answering from the last check (if it is younger than an hour).
    public var refresh: Bool
    public init(refresh: Bool = false) { self.refresh = refresh }
}

/// Answers `updates.snapshot` for MacPeek Remote, from a check that runs in the background: `brew outdated` (local),
/// `npm outdated -g` and `softwareupdate --list` (both ask a server, so each runs at most once a minute and otherwise
/// at most once an hour). The first answer comes at once, with what macOS's own record says and `isChecking` set.
public actor UpdatesMonitor {
    public static let maximumAge: TimeInterval = 3600
    public static let minimumInterval: TimeInterval = 60

    private let service: UpdateStatusService
    private let now: @Sendable () -> Date
    private var macOS: MacOSUpdateState?
    private var homebrew: PackageCheckState?
    private var npm: PackageCheckState?
    private var checkedAt: Date?
    private var startedAt: Date?
    private var running: Task<Void, Never>?

    public init(service: UpdateStatusService, now: @escaping @Sendable () -> Date = { Date() }) {
        self.service = service
        self.now = now
    }

    /// What is known now; starts a check when none ran, the last one is older than an hour, or `refresh` asks for one
    /// (and the last one started more than a minute ago).
    public func snapshot(refresh: Bool = false) -> UpdatesSnapshot {
        if running == nil, shouldCheck(refresh: refresh) { start() }
        return current()
    }

    /// Waits for a running check; for tests and for callers that want the full answer.
    public func finish() async {
        await running?.value
    }

    private func shouldCheck(refresh: Bool) -> Bool {
        let time = now()
        guard let checkedAt else { return true }
        if time.timeIntervalSince(checkedAt) >= Self.maximumAge { return true }
        guard refresh else { return false }
        return startedAt.map { time.timeIntervalSince($0) >= Self.minimumInterval } ?? true
    }

    private func start() {
        startedAt = now()
        let service = self.service
        running = Task {
            async let brew = service.checkHomebrew()
            async let npm = service.checkNpm()
            async let macOS = service.checkMacOS()
            let results = await (brew, npm, macOS)
            self.finished(homebrew: results.0, npm: results.1, macOS: results.2)
        }
    }

    private func finished(homebrew: PackageCheckState, npm: PackageCheckState, macOS: MacOSUpdateState) {
        self.homebrew = homebrew
        self.npm = npm
        // A failed softwareupdate keeps the last list (or macOS's own record), which is still worth showing.
        if case .failed = macOS, let known = (self.macOS ?? service.initialMacOSState()).known {
            self.macOS = known
        } else {
            self.macOS = macOS
        }
        checkedAt = now()
        running = nil
    }

    private func current() -> UpdatesSnapshot {
        let checking = running != nil
        return UpdatesSnapshot(operatingSystem: service.operatingSystem(),
                               macOS: macOS ?? (checking ? service.initialMacOSState().whileChecking : service.initialMacOSState()),
                               homebrew: homebrew ?? (checking ? service.initialHomebrewState().whileChecking : service.initialHomebrewState()),
                               npm: npm ?? (checking ? service.initialNpmState().whileChecking : service.initialNpmState()),
                               checkedAt: checkedAt, isChecking: checking)
    }
}

extension PackageCheckState {
    /// Before a first result: checking, unless the tool isn't there at all.
    var whileChecking: PackageCheckState { self == .notInstalled ? .notInstalled : .checking }
}

extension MacOSUpdateState {
    /// macOS's own record stays on screen while softwareupdate asks Apple; with no record, checking.
    var whileChecking: MacOSUpdateState {
        if case .known = self { return self }
        return .checking
    }

    var known: MacOSUpdateState? {
        if case .known = self { return self }
        return nil
    }
}
