import XCTest
import MacPeekCore
@testable import CleanPeekKit

/// Answers commands from a table; anything else fails.
struct FakeRunner: CommandRunning {
    var answers: [String: String] = [:]
    func run(_ executable: String, _ arguments: [String]) async throws -> CommandOutput {
        let key = ([executable] + arguments).joined(separator: " ")
        guard let answer = answers[key] else { return CommandOutput(stdout: "", stderr: "unknown", status: 1) }
        return CommandOutput(stdout: answer, stderr: "", status: 0)
    }
}

final class TrashBox: @unchecked Sendable {
    let lock = NSLock()
    var trashed: [String] = []
}

final class CleanPeekKitTests: XCTestCase {
    var home: String!
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        home = (NSTemporaryDirectory() as NSString).appendingPathComponent("cleanpeek-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: home)
    }

    @discardableResult
    func file(_ relative: String, bytes: Int, daysOld: Double = 0, fill: UInt8 = 7) throws -> String {
        let path = (home as NSString).appendingPathComponent(relative)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(repeating: fill, count: bytes))
        let date = now.addingTimeInterval(-daysOld * 86_400)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        return path
    }

    func age(_ relative: String, days: Double) throws {
        let path = (home as NSString).appendingPathComponent(relative)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: path)
    }

    func environment(trash: TrashBox = TrashBox(), runner: FakeRunner = FakeRunner(), installed: Set<String> = [],
                     fullDiskAccess: Bool? = true, folderTimeLimit: TimeInterval = 90,
                     measure: (@Sendable (String, StopFlag) -> FileMeasure)? = nil) -> CleanEnvironment {
        var settings = CleanSettings()
        settings.largeFileBytes = 3_000_000
        settings.duplicateMinimumBytes = 1_500_000
        settings.minimumItemBytes = 100_000
        settings.folderTimeLimit = folderTimeLimit
        let home = self.home!
        let measure = measure ?? { path, flag in FileSizer.measure(path, isCancelled: { flag.tick() }) }
        return CleanEnvironment(home: home, runner: runner, isAppInstalled: { installed.contains($0) },
                                hasFullDiskAccess: { fullDiskAccess }, measure: measure,
                                trash: { path in
                                    trash.lock.lock(); trash.trashed.append(path); trash.lock.unlock()
                                    try FileManager.default.removeItem(atPath: path)
                                },
                                volume: { CleanVolume(name: "Test", totalBytes: 100_000_000_000, availableBytes: 5_000_000_000) },
                                now: { [now] in now }, settings: settings)
    }

    func testWithoutFullDiskAccessGuardedFoldersAreNeverOpened() async throws {
        try file("Downloads/Old.dmg", bytes: 300_000, daysOld: 90)
        try file("Documents/big.mov", bytes: 3_200_000)
        try file("Desktop/big.zip", bytes: 3_200_000)
        try file("Movies/Holiday.mov", bytes: 3_200_000, daysOld: 400)
        try file("Library/Caches/com.example.Editor/blob", bytes: 400_000)
        let measured = PathLog()
        let report = await CleanScanner(environment: environment(fullDiskAccess: false, measure: { path, flag in
            measured.add(path)
            return FileSizer.measure(path, isCancelled: { flag.tick() })
        })).scan()

        XCTAssertEqual(report.fullDiskAccess, false)
        let skipped = Set(report.skipped.filter { $0.reason == .needsFullDiskAccess }.map(\.title))
        XCTAssertTrue(skipped.isSuperset(of: ["Downloads", "Documents", "Desktop"]), "\(skipped)")
        for folder in ["Downloads", "Documents", "Desktop"] {
            XCTAssertFalse(report.items.contains { $0.path?.contains("/\(folder)/") == true }, folder)
            XCTAssertFalse(measured.paths.contains { $0.contains("/\(folder)") }, "\(folder) was opened")
        }
        XCTAssertTrue(report.items.contains { $0.path?.hasSuffix("Movies/Holiday.mov") == true }, "unguarded folders are still read")
        XCTAssertTrue(report.items.contains { $0.rule == "cache.app" }, "caches are still read")
    }

    func testPrivacyCachesAreNeverOpened() async throws {
        try file("Library/Caches/com.apple.Music/artwork", bytes: 400_000)
        try file("Library/Caches/com.apple.AMPLibraryAgent/db", bytes: 400_000)
        try file("Library/Caches/com.example.Editor/blob", bytes: 400_000)
        let measured = PathLog()
        let report = await CleanScanner(environment: environment(measure: { path, flag in
            measured.add(path)
            return FileSizer.measure(path, isCancelled: { flag.tick() })
        })).scan()
        XCTAssertFalse(measured.paths.contains { $0.contains("com.apple.Music") || $0.contains("AMPLibraryAgent") })
        XCTAssertFalse(report.items.contains { $0.path?.contains("com.apple.") == true })
        XCTAssertTrue(report.items.contains { $0.path?.hasSuffix("com.example.Editor") == true })
    }

    func testAFolderThatNeverAnswersIsSkippedAndTheScanFinishes() async throws {
        try file("Library/Caches/com.example.Stuck/blob", bytes: 400_000)
        try file("Library/Caches/com.example.Editor/blob", bytes: 400_000)
        let started = Date()
        let report = await CleanScanner(environment: environment(folderTimeLimit: 0.5, measure: { path, flag in
            if path.hasSuffix("com.example.Stuck") {
                // Like a read macOS holds open: no progress, and it ignores the request to stop for a while.
                Thread.sleep(forTimeInterval: 3)
                return FileMeasure()
            }
            return FileSizer.measure(path, isCancelled: { flag.tick() })
        })).scan()
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.5, "the scan did not wait for the stuck folder")
        XCTAssertFalse(report.isScanning)
        XCTAssertTrue(report.skipped.contains { $0.reason == .noAnswer && $0.path.hasSuffix("com.example.Stuck") })
        XCTAssertFalse(report.items.contains { $0.path?.hasSuffix("com.example.Stuck") == true })
        XCTAssertTrue(report.items.contains { $0.path?.hasSuffix("com.example.Editor") == true }, "the rest is still scanned")
    }

    func testABigFolderThatKeepsReadingIsNotCutOff() {
        let result = Bounded.run(idleLimit: 0.3) { flag -> Int in
            for _ in 0..<12 { Thread.sleep(forTimeInterval: 0.1); flag.tick() }
            return 42
        }
        XCTAssertEqual(result, 42, "1.2 s in all, but never 0.3 s without progress")
        XCTAssertNil(Bounded.run(idleLimit: 0.2) { _ -> Int in Thread.sleep(forTimeInterval: 1); return 1 })
    }

    func testScanFindsEachKindOnce() async throws {
        try file("Library/Caches/com.example.Editor/blob", bytes: 400_000)
        try file("Library/Caches/CloudKit/state", bytes: 400_000)
        try file("Library/Caches/Homebrew/bottle.tar.gz", bytes: 500_000)
        try file("Library/Developer/Xcode/DerivedData/App-abc/Build/x.o", bytes: 600_000)
        try file("Library/Logs/DiagnosticReports/crash.ips", bytes: 200_000)
        try file("Downloads/Old.dmg", bytes: 300_000, daysOld: 90)
        try file("Downloads/New.pkg", bytes: 300_000, daysOld: 1)
        try file("Movies/Holiday.mov", bytes: 3_200_000, daysOld: 400)
        try file("Documents/report.pdf", bytes: 2_000_000, fill: 1)
        try file("Downloads/report copy.pdf", bytes: 2_000_000, fill: 1)
        try file("Code/web/package.json", bytes: 10, daysOld: 60)
        try file("Code/web/node_modules/left-pad/index.js", bytes: 300_000, daysOld: 60)
        try age("Code/web/node_modules", days: 60)
        try file("Library/Application Support/com.gone.App/data.db", bytes: 200_000, daysOld: 100)
        try age("Library/Application Support/com.gone.App", days: 100)
        try file("Library/Preferences/com.gone.App.plist", bytes: 1_000, daysOld: 100)

        let report = await CleanScanner(environment: environment()).scan()
        let rules = report.items.map(\.rule)
        XCTAssertEqual(Set(rules.filter { $0 == "cache.homebrew" }).count, 1)
        XCTAssertFalse(report.items.contains { $0.rule == "cache.app" && $0.path?.hasSuffix("Homebrew") == true }, "claimed once")
        XCTAssertFalse(report.items.contains { $0.path?.contains("CloudKit") == true }, "protected caches are never listed")
        XCTAssertTrue(rules.contains("xcode.derivedData"))
        XCTAssertTrue(rules.contains("logs.crashReports"))

        let installers = report.items.filter { $0.rule == "downloads.installer" }
        XCTAssertEqual(installers.first { $0.title == "Old.dmg" }?.isSelectedByDefault, true)
        XCTAssertEqual(installers.first { $0.title == "New.pkg" }?.isSelectedByDefault, false)

        let movie = try XCTUnwrap(report.items.first { $0.rule == "file.large" })
        XCTAssertEqual(movie.safety, .personal)
        XCTAssertFalse(movie.isSelectedByDefault)
        XCTAssertNotNil(movie.note, "an old file says so")

        let duplicate = try XCTUnwrap(report.items.first { $0.rule == "file.duplicate" })
        XCTAssertEqual(duplicate.title, "report copy.pdf", "the copy in Downloads goes, the one in Documents stays")

        let project = try XCTUnwrap(report.items.first { $0.rule == "project.nodeModules" })
        XCTAssertTrue(project.isSelectedByDefault, "untouched for 60 days")

        let leftovers = try XCTUnwrap(report.items.first { $0.rule == "app.leftovers" })
        XCTAssertEqual(leftovers.allPaths.count, 2)

        XCTAssertEqual(Set(report.items.map(\.id)).count, report.items.count, "ids are unique")
        XCTAssertFalse(report.isScanning)
    }

    func testLeftoversOfInstalledAppsAreNotListed() async throws {
        try file("Library/Application Support/com.alive.App/data.db", bytes: 200_000, daysOld: 100)
        try age("Library/Application Support/com.alive.App", days: 100)
        let report = await CleanScanner(environment: environment(installed: ["com.alive.App"])).scan()
        XCTAssertFalse(report.items.contains { $0.rule == "app.leftovers" })
    }

    func testCleanDeletesCachesKeepsFolderAndTrashesPersonalFiles() async throws {
        let cache = try file("Library/Caches/com.example.Editor/blob", bytes: 400_000)
        let movie = try file("Movies/Holiday.mov", bytes: 3_200_000, daysOld: 400)
        let trash = TrashBox()
        let monitor = CleanMonitor(environment: environment(trash: trash))
        let report = await monitor.scan()
        let ids = report.items.filter { $0.path == (cache as NSString).deletingLastPathComponent || $0.path == movie }.map(\.id)
        XCTAssertEqual(ids.count, 2)
        let run = try await monitor.clean(CleanRequest(scanID: report.scanID, itemIDs: ids), requestedBy: "Test")
        XCTAssertEqual(Set(run.results.map(\.outcome)), [.deleted, .trashed])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache))
        XCTAssertTrue(FileManager.default.fileExists(atPath: (cache as NSString).deletingLastPathComponent), "the cache folder stays")
        XCTAssertEqual(trash.trashed, [movie])
        let after = await monitor.report(startIfNeeded: false)
        XCTAssertFalse(after.items.contains { ids.contains($0.id) }, "removed items leave the list")
        XCTAssertEqual(after.lastRun?.id, run.id)
    }

    /// Locks a file, so not even its owner can remove it.
    private func keepInPlace(_ path: String) throws {
        #if os(macOS)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path)
        #else
        throw XCTSkip("locked files are a macOS feature")
        #endif
    }

    /// When files stay behind, the item is `partial` (not `deleted`), counts only what was freed, stays in the list,
    /// and says why instead of asking to quit an app.
    func testCleanThatLeavesFilesBehindIsPartial() async throws {
        let gone = try file(".npm/_cacache/tmp/blob", bytes: 100_000)
        let stuck = try file(".npm/_cacache/index-v5/c1/entry", bytes: 400_000)
        try keepInPlace(stuck)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: stuck) }
        let folder = home + "/.npm/_cacache"
        let item = CleanItem(category: .developer, rule: "cache.npm", title: "npm cache", detail: "", path: folder,
                             sizeBytes: 500_000, safety: .safe, method: .deleteContents)

        let run = await CleanExecutor(environment: environment()).clean([item], requestedBy: "Test")
        let result = try XCTUnwrap(run.results.first)
        XCTAssertEqual(result.outcome, .partial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stuck))
        XCTAssertLessThan(result.sizeBytes, 500_000, "only what was freed counts")
        XCTAssertEqual(run.deletedBytes, result.sizeBytes)
        XCTAssertEqual(run.partialCount, 1)
        XCTAssertFalse(run.isComplete)
        XCTAssertTrue(run.summary.contains("1 only partly removed"), run.summary)
        let message = try XCTUnwrap(result.message)
        XCTAssertTrue(message.contains("macOS didn't allow removing them"), message)
        XCTAssertFalse(message.contains("Quit the app"), message)
    }

    func testFilesStuckForNothingFreedFail() async throws {
        let stuck = try file("Library/Caches/com.example.Locked/data/blob", bytes: 300_000)
        try keepInPlace(stuck)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: stuck) }
        let item = CleanItem(category: .cachesAndLogs, rule: "cache.app", title: "Locked cache", detail: "",
                             path: home + "/Library/Caches/com.example.Locked", sizeBytes: 300_000, safety: .safe, method: .deleteContents)
        let run = await CleanExecutor(environment: environment()).clean([item], requestedBy: "Test")
        XCTAssertEqual(run.results.first?.outcome, .failed)
        XCTAssertEqual(run.deletedBytes, 0)
        XCTAssertEqual(run.summary, "1 not removed")
    }

    func testLeftBehindMessageNamesAnotherOwnerAndHowToFixIt() {
        let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                             userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))])
        let owned = CleanExecutor.leftBehindMessage(path: "/Users/a/.npm/_cacache", failures: 2, error: denied, foreignOwned: true)
        XCTAssertTrue(owned.hasPrefix("2 items in this folder stayed because another user account owns them"), owned)
        XCTAssertTrue(owned.contains(#"sudo chown -R "$USER" '/Users/a/.npm/_cacache'"#), owned)

        let locked = CleanExecutor.leftBehindMessage(path: "/Users/a/x", failures: 1, error: denied, foreignOwned: false)
        XCTAssertTrue(locked.hasPrefix("1 item in this folder stayed because macOS didn't allow removing them"), locked)
        XCTAssertFalse(locked.contains("chown"))

        let busy = CleanExecutor.leftBehindMessage(path: "/Users/a/x", failures: nil, error: NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY)),
                                                   foreignOwned: false)
        XCTAssertTrue(busy.hasPrefix("Some files stayed ("), busy)
        XCTAssertTrue(busy.hasSuffix("If an app is using them, quit it and clean again."), busy)

        XCTAssertTrue(CleanExecutor.isPermissionError(denied))
        XCTAssertFalse(CleanExecutor.isPermissionError(NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))))
    }

    func testForeignOwnedFindsFilesOfAnotherUser() throws {
        let path = try file(".npm/_cacache/index-v5/c1/entry", bytes: 10)
        let folder = home + "/.npm/_cacache"
        XCTAssertFalse(CleanExecutor.foreignOwned(in: folder))
        XCTAssertTrue(CleanExecutor.foreignOwned(in: folder, uid: getuid() + 1), "seen as another user's")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    // MARK: What this account can't remove

    /// Folders whose names start with "root" stand in for another account's.
    private func blockingEnvironment(trash: TrashBox = TrashBox()) -> CleanEnvironment {
        environment(trash: trash, measure: { path, flag in
            FileSizer.measure(path, isCancelled: { flag.tick() },
                              folderBlock: { ($0 as NSString).lastPathComponent.hasPrefix("root") ? .otherOwner : nil })
        })
    }

    func testAPartlyBlockedFolderOffersOnlyWhatCanGo() async throws {
        try file(".npm/_cacache/mine/a", bytes: 400_000)
        try file(".npm/_cacache/root1/b", bytes: 300_000)
        try file(".npm/_cacache/root1/deep/c", bytes: 200_000)
        let report = await CleanScanner(environment: blockingEnvironment()).scan()
        let item = try XCTUnwrap(report.items.first { $0.rule == "cache.npm" })
        let blocked = try XCTUnwrap(item.blocked)
        XCTAssertEqual(blocked.reason, .otherOwner)
        // Shares, because Linux reports allocated sizes in other units.
        XCTAssertEqual(Double(blocked.bytes) / Double(blocked.bytes + item.sizeBytes), 1.0 / 3, accuracy: 0.03,
                       "a writable folder inside can still be emptied")
        XCTAssertTrue(item.isRemovable)
        XCTAssertTrue(item.isSelectedByDefault)
        XCTAssertNil(item.note, "a schedule still cleans it")
        XCTAssertEqual(report.blockedItems.map(\.id), [item.id])
        XCTAssertEqual(report.recommendedBytes, item.sizeBytes)
    }

    func testAWhollyBlockedFolderIsNotOffered() async throws {
        try file(".npm/_cacache/root1/b", bytes: 300_000)
        try file(".npm/_cacache/index", bytes: 2_000)
        let report = await CleanScanner(environment: blockingEnvironment()).scan()
        let item = try XCTUnwrap(report.items.first { $0.rule == "cache.npm" })
        XCTAssertTrue(item.isWhollyBlocked)
        XCTAssertFalse(item.isRemovable)
        XCTAssertFalse(item.isSelectedByDefault)
        XCTAssertEqual(item.blocked?.bytes, item.sizeBytes)
        XCTAssertEqual(report.removableBytes, 0)
        XCTAssertTrue(report.listedItems(in: .developer).isEmpty)
        XCTAssertNotNil(CleanExecutor(environment: environment()).problem(with: item))
    }

    func testAReportSaysNothingIsBlockedWhenItIsNot() async throws {
        try file(".npm/_cacache/a", bytes: 400_000)
        let report = await CleanScanner(environment: environment()).scan()
        XCTAssertNil(report.items.first { $0.rule == "cache.npm" }?.blocked)
        XCTAssertTrue(report.blockedItems.isEmpty)
    }

    func testTheCommandIsSafeToPaste() {
        let reason = CleanBlock.Reason.otherOwner
        XCTAssertEqual(reason.command(for: "/Users/a/it's $(rm)"), #"sudo chown -R "$USER" '/Users/a/it'\''s $(rm)'"#)
        XCTAssertEqual(CleanBlock.Reason.locked.command(for: "/a"), "chflags -R nouchg '/a'")
        XCTAssertNil(CleanBlock.Reason.notReadable.command(for: "/a"))
    }

    func testBlockedSurvivesTheWireAndAnUnknownReason() throws {
        let item = CleanItem(category: .developer, rule: "cache.npm", title: "npm cache", detail: "", path: "/a", sizeBytes: 5,
                             safety: .safe, method: .deleteContents, blocked: CleanBlock(bytes: 7, reason: .otherOwner))
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(CleanItem.self, from: data), item)
        let later = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "otherOwner", with: "quarantined")
        XCTAssertEqual(try JSONDecoder().decode(CleanItem.self, from: Data(later.utf8)).blocked?.reason, .notReadable)
    }

    func testReadOnlyFoldersOfOnesOwnAreCleaned() async throws {
        let blob = try file("Library/Caches/com.example.Go/mod/pkg/blob", bytes: 400_000)
        let folder = (blob as NSString).deletingLastPathComponent
        XCTAssertEqual(chmod(folder, 0o555), 0)
        defer { _ = chmod(folder, 0o755) }
        let monitor = CleanMonitor(environment: environment())
        let report = await monitor.scan()
        let item = try XCTUnwrap(report.items.first { $0.path?.hasSuffix("com.example.Go") == true })
        XCTAssertNil(item.blocked)
        let run = try await monitor.clean(CleanRequest(scanID: report.scanID, itemIDs: [item.id]), requestedBy: "You")
        XCTAssertEqual(run.results.map(\.outcome), [.deleted])
        XCTAssertFalse(FileManager.default.fileExists(atPath: blob))
    }

    /// A clean that takes all it could leaves only the blocked part on the list, unticked.
    func testAfterAPartialCleanOnlyTheBlockedPartIsListed() async throws {
        #if os(macOS)
        try file(".npm/_cacache/mine/a", bytes: 400_000)
        let stuck = try file(".npm/_cacache/other/b", bytes: 300_000)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: stuck)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: stuck) }
        let monitor = CleanMonitor(environment: environment())
        let report = await monitor.scan()
        let item = try XCTUnwrap(report.items.first { $0.rule == "cache.npm" })
        XCTAssertEqual(item.blocked?.reason, .locked)
        let run = try await monitor.clean(CleanRequest(scanID: report.scanID, itemIDs: [item.id]), requestedBy: "You")
        XCTAssertEqual(run.results.map(\.outcome), [.partial])
        XCTAssertEqual(run.deletedBytes, item.sizeBytes)
        let after = await monitor.report(startIfNeeded: false)
        XCTAssertEqual(after.items.first { $0.id == item.id }?.isWhollyBlocked, true)
        #else
        throw XCTSkip("locked files are a macOS feature")
        #endif
    }

    func testOldConsolesReadPartialAsFailed() throws {
        let decoded = try JSONDecoder().decode([CleanItemResult.Outcome].self, from: Data(#"["partial","later"]"#.utf8))
        XCTAssertEqual(decoded, [.partial, .failed])
    }

    /// With the Trash ticked, it is emptied after everything else, so what the clean moved there goes too, even when
    /// the Trash comes first in the list.
    func testTickedTrashIsEmptiedLastWithWhatTheCleanMovedThere() async throws {
        let old = try file(".Trash/old.zip", bytes: 200_000)
        let movie = try file("Movies/Holiday.mov", bytes: 3_200_000, daysOld: 400)
        let trashFolder = home + "/.Trash"
        var env = environment()
        env.trash = { path in
            try FileManager.default.moveItem(atPath: path, toPath: trashFolder + "/" + (path as NSString).lastPathComponent)
        }
        let emptyTrash = CleanItem(category: .trashAndInstallers, rule: "trash", title: "Trash", detail: "", path: trashFolder,
                                   sizeBytes: 200_000, safety: .review, method: .emptyTrash)
        let movieItem = CleanItem(category: .largeFiles, rule: "large", title: "Holiday.mov", detail: "", path: movie,
                                  sizeBytes: 3_200_000, modified: now.addingTimeInterval(-400 * 86_400), safety: .personal, method: .trash)
        let report = CleanReport(scanID: "s", items: [emptyTrash, movieItem])

        let estimate = report.estimate([emptyTrash.id, movieItem.id])
        XCTAssertTrue(estimate.emptiesTrash)
        XCTAssertEqual(estimate.trashedBytes, 0, "nothing is left in the Trash")
        XCTAssertEqual(estimate.freedBytes, 3_400_000)
        XCTAssertEqual(report.estimate([movieItem.id]).trashedBytes, 3_200_000, "without the Trash ticked it waits there")

        let run = await CleanExecutor(environment: env).clean([emptyTrash, movieItem], requestedBy: "Test")
        XCTAssertEqual(run.results.map(\.itemID), [movieItem.id, emptyTrash.id], "the Trash goes last")
        XCTAssertEqual(run.results.map(\.outcome), [.deleted, .deleted])
        XCTAssertEqual(run.trashedBytes, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old))
        XCTAssertFalse(FileManager.default.fileExists(atPath: movie))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trashFolder), [], "the Trash is empty")
    }

    func testCleanRefusesAnOldScan() async throws {
        try file("Library/Caches/com.example.Editor/blob", bytes: 400_000)
        let monitor = CleanMonitor(environment: environment())
        let report = await monitor.scan()
        do {
            _ = try await monitor.clean(CleanRequest(scanID: "other", itemIDs: report.items.map(\.id)), requestedBy: "Test")
            XCTFail("an old scan id is refused")
        } catch let error as CleanError {
            XCTAssertEqual(error.code, .staleScan)
        }
    }

    func testExecutorRefusesUnsafePaths() throws {
        let executor = CleanExecutor(environment: environment())
        func item(_ path: String, method: CleanMethod = .delete, safety: CleanSafety = .safe, modified: Date? = nil) -> CleanItem {
            CleanItem(category: .cachesAndLogs, rule: "test", title: "t", detail: "", path: path, sizeBytes: 1, modified: modified,
                      safety: safety, method: method)
        }
        XCTAssertNotNil(executor.problem(with: item("/etc/hosts")), "outside home")
        XCTAssertNotNil(executor.problem(with: item(home + "/Library/../Documents")), "not a plain path")
        try FileManager.default.createDirectory(atPath: home + "/Documents", withIntermediateDirectories: true)
        XCTAssertNotNil(executor.problem(with: item(home + "/Documents")), "a folder people keep files in")
        XCTAssertNotNil(executor.problem(with: item(home + "/Library/Caches", method: .deleteContents)))

        let target = try file("Documents/real.txt", bytes: 10)
        try FileManager.default.createSymbolicLink(atPath: home + "/link", withDestinationPath: target)
        XCTAssertNotNil(executor.problem(with: item(home + "/link")), "a symbolic link")

        let personal = try file("Movies/a.mov", bytes: 10, daysOld: 5)
        XCTAssertNil(executor.problem(with: item(personal, method: .trash, safety: .personal, modified: now.addingTimeInterval(-5 * 86_400))))
        XCTAssertNotNil(executor.problem(with: item(personal, method: .trash, safety: .personal, modified: now)), "changed since the scan")

        let simulator = CleanItem(category: .developer, rule: "simulator.unavailable", title: "s", detail: "", path: nil, sizeBytes: 1,
                                  safety: .safe, method: .simulatorDevice, target: "not-a-uuid; rm -rf /")
        XCTAssertNotNil(executor.problem(with: simulator))
    }

    func testEstimateSplitsFreedFromTrashed() {
        let report = CleanReport(scanID: "s", items: [
            CleanItem(category: .cachesAndLogs, rule: "a", title: "a", detail: "", path: "/a", sizeBytes: 100, safety: .safe,
                      method: .deleteContents, isSelectedByDefault: true),
            CleanItem(category: .largeFiles, rule: "b", title: "b", detail: "", path: "/b", sizeBytes: 50, safety: .personal, method: .trash,
                      isSelectedByDefault: true),
            CleanItem(category: .containersAndModels, rule: "c", title: "c", detail: "", path: "/c", sizeBytes: 999, safety: .review,
                      method: .openPeek, target: "modelpeek"),
        ], volume: CleanVolume(name: "v", totalBytes: 1000, availableBytes: 10))
        XCTAssertEqual(report.defaultSelection.count, 1, "personal files are never ticked by default")
        let estimate = report.estimate(Set(report.items.map(\.id)))
        XCTAssertEqual(estimate.freedBytes, 100)
        XCTAssertEqual(estimate.trashedBytes, 50)
        XCTAssertEqual(estimate.itemCount, 2, "items removed elsewhere are not counted")
        XCTAssertEqual(estimate.availableAfterBytes, 110)
    }

    func testScheduleOnlyTakesSafeSelfHealingItems() {
        let safe = CleanItem(category: .cachesAndLogs, rule: "a", title: "a", detail: "", path: "/a", sizeBytes: 1, safety: .safe,
                             method: .deleteContents, isSelectedByDefault: true)
        let trash = CleanItem(category: .trashAndInstallers, rule: "b", title: "b", detail: "", path: "/b", sizeBytes: 1, safety: .review,
                              method: .trash, isSelectedByDefault: true)
        XCTAssertTrue(CleanSchedule.eligible(safe))
        XCTAssertFalse(CleanSchedule.eligible(trash))
        var schedule = CleanSchedule(frequency: .weekly, lastRun: now)
        XCTAssertFalse(schedule.isDue(now: now.addingTimeInterval(86_400)))
        XCTAssertTrue(schedule.isDue(now: now.addingTimeInterval(8 * 86_400)))
        schedule.frequency = .off
        XCTAssertFalse(schedule.isDue(now: now.addingTimeInterval(800 * 86_400)))
    }

    func testParsers() {
        let devices = """
        {"devices":{"rt":[{"udid":"8174B255-2E5B-4984-B6D9-BB7F192749F0","name":"iPhone 12","isAvailable":false,"availabilityError":"runtime profile not found"},
        {"udid":"A78A672F-E477-4C4A-A88B-AD83A09C6473","name":"iPhone 17","isAvailable":true}]}}
        """
        XCTAssertEqual(SimulatorParsing.unavailableDevices(devices).map(\.name), ["iPhone 12"])
        let runtimes = """
        {"1EF8DC50-D282-4E92-979B-AD88453FC704":{"identifier":"1EF8DC50-D282-4E92-979B-AD88453FC704","platformIdentifier":"com.apple.platform.iphonesimulator","version":"17.0","sizeBytes":8338867041,"deletable":true,"lastUsedAt":"2024-01-01T00:00:00Z"}}
        """
        let runtime = SimulatorParsing.runtimes(runtimes).first
        XCTAssertEqual(runtime?.platform, "iOS")
        XCTAssertEqual(runtime?.sizeBytes, 8_338_867_041)
        XCTAssertNotNil(runtime?.lastUsed)
        let docker = """
        {"Type":"Images","Size":"1.5GB","Reclaimable":"500MB (33%)"}
        {"Type":"Build Cache","Size":"200MB","Reclaimable":"200MB"}
        """
        let usage = DockerParsing.diskUsage(docker)
        XCTAssertEqual(usage.total, 1_700_000_000)
        XCTAssertEqual(usage.reclaimable, 700_000_000)
        XCTAssertTrue(CleanRules.looksLikeBundleID("com.example.App"))
        XCTAssertFalse(CleanRules.looksLikeBundleID("Google"))
        XCTAssertEqual(CleanRules.bundleID(fromLibraryName: "com.example.App.savedState"), "com.example.App")
        XCTAssertEqual(RunningApps.bundleIDs(fromProcessList: "/bin/zsh\n"), [])
    }

    func testOlderConsolesDecodeNewValues() throws {
        let json = #"{"id":"x","category":"somethingNew","rule":"r","title":"t","detail":"d","relatedPaths":[],"sizeBytes":1,"safety":"weird","method":"vanish","isSelectedByDefault":false}"#
        let item = try JSONDecoder().decode(CleanItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.category, .other)
        XCTAssertEqual(item.safety, .personal)
        XCTAssertEqual(item.method, .infoOnly)
        XCTAssertFalse(item.isRemovable)
    }
}

final class PathLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ path: String) { lock.lock(); list.append(path); lock.unlock() }
    var paths: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

final class CleanPurgeableFallbackTests: XCTestCase {
    private let gb: UInt64 = 1_000_000_000

    func testZeroFromABackgroundServiceIsNotReported() {
        let volume = CleanVolume(name: "Macintosh HD", totalBytes: 245 * gb, availableBytes: 55 * gb, availableForImportantBytes: 0)
        XCTAssertFalse(volume.purgeableIsKnown)
        XCTAssertNil(volume.importantUsageBytes)
        XCTAssertEqual(volume.purgeableBytes, 0)
    }

    /// The low-disk alert must see the free space, not the 0 a background service is told.
    func testTheLowDiskReadingFallsBackToTheFreeSpace() {
        let volume = CleanVolume(name: "Macintosh HD", totalBytes: 245 * gb, availableBytes: 55 * gb, availableForImportantBytes: 0)
        let reading = StartupDiskReading(monitor: nil, volume: { volume }).read()
        XCTAssertEqual(reading?.availableBytes, 55 * gb)
    }

    func testAReportedFigureIsUsed() {
        let volume = CleanVolume(name: "Macintosh HD", totalBytes: 245 * gb, availableBytes: 55 * gb, availableForImportantBytes: 73 * gb)
        XCTAssertTrue(volume.purgeableIsKnown)
        XCTAssertEqual(volume.purgeableBytes, 18 * gb)
        XCTAssertEqual(StartupDiskReading(monitor: nil, volume: { volume }).read()?.availableBytes, 73 * gb)
    }
}
