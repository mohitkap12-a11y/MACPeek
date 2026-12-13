import XCTest
@testable import UpdatePeekKit
import MacPeekCore

private final class CountingChecker: HomebrewChecking, NpmChecking, MacOSUpdateChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var _brew = 0, _npm = 0, _macOS = 0
    var packages: [OutdatedPackage]
    var updates: Result<[MacOSUpdate], Error>
    init(packages: [OutdatedPackage] = [], updates: Result<[MacOSUpdate], Error> = .success([])) {
        self.packages = packages
        self.updates = updates
    }
    var counts: (brew: Int, npm: Int, macOS: Int) { lock.lock(); defer { lock.unlock() }; return (_brew, _npm, _macOS) }
    func outdated() async throws -> PackageReport {
        // Both protocols share this method; npm and Homebrew are told apart by what the test listed.
        lock.lock(); _brew += 1; lock.unlock()
        return PackageReport(packages: packages, checkedAt: Date(timeIntervalSince1970: 0))
    }
    func list() async throws -> [MacOSUpdate] {
        lock.lock(); _macOS += 1; lock.unlock()
        return try updates.get()
    }
}

private struct Present: HomebrewLocating, NpmLocating {
    let present: Bool
    func brewPath() -> String? { present ? "/opt/homebrew/bin/brew" : nil }
    func npmPath() -> String? { present ? "/opt/homebrew/bin/npm" : nil }
}

private struct Record: SoftwareUpdateRecordReading {
    let report: MacOSUpdateReport?
    func read() -> MacOSUpdateReport? { report }
}

private struct OS: OperatingSystemProviding {
    func current() -> OperatingSystemInfo { OperatingSystemInfo(major: 15, minor: 1, patch: 0, build: "24B83") }
}

private struct NoInstaller: NpmInstalling { func install(_ name: String) async throws {} }

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now = Date(timeIntervalSince1970: 1_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return _now }
    func advance(_ seconds: TimeInterval) { lock.lock(); _now += seconds; lock.unlock() }
}

final class UpdatesMonitorTests: XCTestCase {
    private let wget = OutdatedPackage(name: "wget", kind: .formula, installedVersions: ["1.24"], currentVersion: "1.25")

    private func monitor(_ checker: CountingChecker, present: Bool = true, record: MacOSUpdateReport? = nil,
                         clock: Clock) -> UpdatesMonitor {
        let service = UpdateStatusService(os: OS(), locator: Present(present: present), homebrew: checker,
                                          npmLocator: Present(present: present), npm: checker, npmInstaller: NoInstaller(),
                                          macOSRecord: Record(report: record), macOSChecker: checker)
        return UpdatesMonitor(service: service, now: { clock.now })
    }

    func testTheFirstAnswerComesAtOnceAndTheCheckFillsItIn() async {
        let checker = CountingChecker(packages: [wget], updates: .success([MacOSUpdate(name: "Safari", version: "18.2", label: "Safari18.2")]))
        let clock = Clock()
        let monitor = monitor(checker, clock: clock)
        let first = await monitor.snapshot()
        XCTAssertTrue(first.isChecking)
        XCTAssertNil(first.checkedAt)
        XCTAssertEqual(first.macOS, .checking)
        XCTAssertEqual(first.homebrew, .checking)
        await monitor.finish()
        let done = await monitor.snapshot()
        XCTAssertFalse(done.isChecking)
        XCTAssertEqual(done.checkedAt, clock.now)
        XCTAssertEqual(done.homebrewPackages, [wget])
        XCTAssertEqual(done.macOSUpdates.map(\.label), ["Safari18.2"])
        XCTAssertEqual(done.count, 3)   // wget from Homebrew and from npm (one fake for both), and Safari
        XCTAssertEqual(done.operatingSystem.versionString, "15.1")
    }

    func testAnswersFromTheLastCheckForAnHourAndRefreshesAtMostOnceAMinute() async {
        let checker = CountingChecker()
        let clock = Clock()
        let monitor = monitor(checker, clock: clock)
        _ = await monitor.snapshot()
        await monitor.finish()
        XCTAssertEqual(checker.counts.macOS, 1)

        clock.advance(30)
        _ = await monitor.snapshot()
        await monitor.finish()
        XCTAssertEqual(checker.counts.macOS, 1, "a fresh result is reused")
        _ = await monitor.snapshot(refresh: true)
        await monitor.finish()
        XCTAssertEqual(checker.counts.macOS, 1, "a refresh within a minute of the last check is ignored")

        clock.advance(40)
        let refreshing = await monitor.snapshot(refresh: true)
        XCTAssertTrue(refreshing.isChecking)
        guard case .known(let report) = refreshing.macOS else { return XCTFail("the last result stays while a new check runs") }
        XCTAssertEqual(report.source, .softwareUpdateTool)
        await monitor.finish()
        XCTAssertEqual(checker.counts.macOS, 2)

        clock.advance(UpdatesMonitor.maximumAge)
        _ = await monitor.snapshot()
        await monitor.finish()
        XCTAssertEqual(checker.counts.macOS, 3, "an hour-old result is checked again")
    }

    func testToolsThatArentInstalledSayso() async {
        let checker = CountingChecker()
        let monitor = monitor(checker, present: false, clock: Clock())
        let first = await monitor.snapshot()
        XCTAssertEqual(first.homebrew, .notInstalled)
        XCTAssertEqual(first.npm, .notInstalled)
        await monitor.finish()
        let done = await monitor.snapshot()
        XCTAssertEqual(done.homebrew, .notInstalled)
        XCTAssertEqual(checker.counts.brew, 0)
    }

    func testAFailedMacOSCheckKeepsWhatMacOSsRecordSays() async {
        let record = MacOSUpdateReport(updates: [MacOSUpdate(name: "macOS Sequoia 15.2", version: "15.2")], source: .macOSRecord, checkedAt: nil)
        let checker = CountingChecker(updates: .failure(UpdatePeekError.operationFailed("offline")))
        let monitor = monitor(checker, record: record, clock: Clock())
        let first = await monitor.snapshot()
        XCTAssertEqual(first.macOS, .known(record), "macOS's own record shows while softwareupdate asks")
        await monitor.finish()
        let done = await monitor.snapshot()
        XCTAssertEqual(done.macOS, .known(record))
    }

    func testTheSnapshotRoundTripsAsJSON() throws {
        let snapshot = UpdatesSnapshot(operatingSystem: OS().current(),
                                       macOS: .known(MacOSUpdateReport(updates: [MacOSUpdate(name: "Safari", label: "Safari18.2")], source: .softwareUpdateTool, checkedAt: Date(timeIntervalSince1970: 5))),
                                       homebrew: .checked(PackageReport(packages: [wget], checkedAt: Date(timeIntervalSince1970: 5))),
                                       npm: .failed(message: "npm could not be checked.", retryable: true),
                                       checkedAt: Date(timeIntervalSince1970: 5), isChecking: true)
        let decoded = try JSONDecoder().decode(UpdatesSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded, snapshot)
        // An update from a MacPeek before 2.3 (no label) still decodes.
        let old = try JSONDecoder().decode(MacOSUpdate.self, from: Data(#"{"name":"Safari","version":"18.2"}"#.utf8))
        XCTAssertNil(old.label)
    }
}
