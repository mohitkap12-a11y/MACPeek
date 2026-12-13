import XCTest
@testable import UpdatePeekKit
import PrivilegedOpsKit

final class AdminUpdatesTests: XCTestCase {
    private let cask = OutdatedPackage(name: "some-driver", kind: .cask, installedVersions: ["1.0"], currentVersion: "1.1")
    private let npm = OutdatedPackage(name: "typescript", kind: .npm, installedVersions: ["5.6.0"], currentVersion: "5.7.2")
    private let formula = OutdatedPackage(name: "wget", kind: .formula, installedVersions: ["1.24"], currentVersion: "1.25")

    func testOnlyListedCasksAndNpmPackages() {
        let known = [cask, npm, formula]
        XCTAssertEqual(AdminUpdates.task(for: cask, among: known), AdminTask(kind: .brewCask, name: "some-driver", upgrade: true))
        XCTAssertEqual(AdminUpdates.task(for: npm, among: known), AdminTask(kind: .npmGlobal, name: "typescript"))
        XCTAssertNil(AdminUpdates.task(for: formula, among: known))
        XCTAssertNil(AdminUpdates.task(for: cask, among: [npm]))
        let bad = OutdatedPackage(name: "--force", kind: .cask, installedVersions: [], currentVersion: "1")
        XCTAssertNil(AdminUpdates.task(for: bad, among: [bad]))
    }

    func testScriptAndResults() throws {
        let task = AdminTask(kind: .brewCask, name: "some-driver", upgrade: true)
        let script = try AdminUpdates.appleScript(for: task, user: "me", tools: AdminTools(brew: "/opt/homebrew/bin/brew")).get()
        XCTAssertTrue(script.hasPrefix("do shell script "))
        XCTAssertTrue(script.contains("with administrator privileges"))
        XCTAssertTrue(script.contains("'upgrade' '--cask' 'some-driver'"))
        XCTAssertThrowsError(try AdminUpdates.appleScript(for: task, user: "me", tools: AdminTools()).get())
        XCTAssertEqual(AdminUpdates.result(for: task, status: 1, stdout: "", stderr: "execution error: User canceled. (-128)"), .failed("Cancelled."))
        XCTAssertTrue(AdminUpdates.result(for: task, status: 0, stdout: "", stderr: "").ok)
        XCTAssertFalse(AdminUpdates.result(for: task, status: 1, stdout: "", stderr: "Error: boom").ok)
    }
}
