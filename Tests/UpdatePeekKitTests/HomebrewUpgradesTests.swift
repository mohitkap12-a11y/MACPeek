import XCTest
@testable import UpdatePeekKit
import MacPeekCore
import PrivilegedOpsKit

private final class Runner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [[String]] = []
    let output: CommandOutput
    init(status: Int32, stdout: String = "", stderr: String = "") { output = CommandOutput(stdout: stdout, stderr: stderr, status: status) }
    var calls: [[String]] { lock.lock(); defer { lock.unlock() }; return _calls }
    func run(_ executable: String, _ arguments: [String]) async throws -> CommandOutput {
        lock.lock(); _calls.append([executable] + arguments); lock.unlock()
        return output
    }
}

private struct Brew: HomebrewLocating { func brewPath() -> String? { "/opt/homebrew/bin/brew" } }

final class HomebrewUpgradesTests: XCTestCase {
    private let wget = OutdatedPackage(name: "wget", kind: .formula, installedVersions: ["1.24"], currentVersion: "1.25")
    private let zoom = OutdatedPackage(name: "zoom", kind: .cask, installedVersions: ["6.1"], currentVersion: "6.2")

    func testUpgradesAFormulaOrACaskAsTheUserWithAFixedCommand() async {
        let runner = Runner(status: 0)
        let upgrader = BrewUpgrader(runner: runner, locator: Brew())
        let formula = await upgrader.upgrade(wget)
        let cask = await upgrader.upgrade(zoom)
        XCTAssertEqual(formula, .upgraded)
        XCTAssertEqual(cask, .upgraded)
        let env = ["/usr/bin/env", "HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1", "HOMEBREW_NO_ENV_HINTS=1", "/opt/homebrew/bin/brew"]
        XCTAssertEqual(runner.calls, [env + ["upgrade", "wget"], env + ["upgrade", "--cask", "zoom"]])
    }

    func testACaskWhoseInstallerAsksForSudoNeedsThePasswordRoute() async {
        let runner = Runner(status: 1, stderr: "==> Running installer for zoom\nsudo: a terminal is required to read the password; either use the -S option")
        let outcome = await BrewUpgrader(runner: runner, locator: Brew()).upgrade(zoom)
        XCTAssertEqual(outcome, .needsPassword)
        let other = await BrewUpgrader(runner: Runner(status: 1, stderr: "Error: Download failed"), locator: Brew()).upgrade(zoom)
        XCTAssertEqual(other, .failed(message: "Homebrew could not update zoom."))
    }

    func testRefusesNamesThatCouldBeOptionsAndNpmPackages() async {
        let runner = Runner(status: 0)
        let upgrader = BrewUpgrader(runner: runner, locator: Brew())
        let option = await upgrader.upgrade(OutdatedPackage(name: "--force", kind: .formula, installedVersions: [], currentVersion: "1"))
        let npm = await upgrader.upgrade(OutdatedPackage(name: "typescript", kind: .npm, installedVersions: [], currentVersion: "5"))
        XCTAssertEqual(option, .failed(message: "MacPeek can't update a package with that name."))
        XCTAssertEqual(npm, .failed(message: "MacPeek can't update a package with that name."))
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testMacOSUpdatesInstallByLabelOrAllRecommended() {
        XCTAssertEqual(MacOSInstall.task(for: MacOSUpdate(name: "Safari", label: "Safari18.2VenturaAuto-18.2")),
                       AdminTask(kind: .macOSUpdate, name: "Safari18.2VenturaAuto-18.2"))
        XCTAssertNil(MacOSInstall.task(for: MacOSUpdate(name: "Safari")), "macOS's own record has no label")
        XCTAssertNil(MacOSInstall.task(for: MacOSUpdate(name: "x", label: "-x")), "a label can't be an option")
        XCTAssertEqual(MacOSInstall.allRecommended.name, AdminTask.allRecommended)
        XCTAssertTrue(MacOSInstall.offersAllRecommended([MacOSUpdate(name: "Safari")]))
        XCTAssertFalse(MacOSInstall.offersAllRecommended([MacOSUpdate(name: "Beta", isRecommended: false)]))
        XCTAssertEqual(AdminUpdates.prompt(for: MacOSInstall.allRecommended), "MacPeek wants to install every recommended macOS update.")
    }
}
