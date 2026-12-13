import XCTest
@testable import PrivilegedOpsKit

final class AdminValidationTests: XCTestCase {
    func testLabelsNamesAndUsers() {
        for label in ["macOS Sequoia 15.2-24C101", "Command Line Tools for Xcode-16.2", "Safari18.2VenturaAuto-18.2", "XProtectPlistConfigData_10_15-5303"] {
            XCTAssertTrue(AdminValidation.isMacOSUpdateLabel(label), label)
        }
        for label in ["", "-a", " x", "a;b", "a$(x)", "a\nb", "a`b`", "a'b", "a\"b", String(repeating: "a", count: 201)] {
            XCTAssertFalse(AdminValidation.isMacOSUpdateLabel(label), label)
        }
        XCTAssertTrue(AdminValidation.isNpmPackageName("@anthropic-ai/claude-code"))
        XCTAssertTrue(AdminValidation.isNpmPackageName("typescript"))
        for name in ["", "-g", "TypeScript", "@a", "@a/b/c", ".x", "a b", "a;b", "../x"] {
            XCTAssertFalse(AdminValidation.isNpmPackageName(name), name)
        }
        XCTAssertTrue(AdminValidation.isBrewName("homebrew/cask/visual-studio-code"))
        XCTAssertTrue(AdminValidation.isBrewName("python@3.13"))
        for name in ["", "--cask", "-x", "a b", "a/../b", "a/b/c/d", "a;b"] {
            XCTAssertFalse(AdminValidation.isBrewName(name), name)
        }
        XCTAssertTrue(AdminValidation.isUserName("lab.admin"))
        for user in ["", "-u", ".x", "a b", "a,b", "root\nALL", "a:b"] {
            XCTAssertFalse(AdminValidation.isUserName(user), user)
        }
        XCTAssertNotNil(AdminValidation.problem(with: AdminTask(kind: .npmGlobal, name: "x", upgrade: true)))
        XCTAssertNil(AdminValidation.problem(with: AdminTask(kind: .brewCask, name: "x", upgrade: true)))
    }

    func testTaskDecodesWithoutUpgrade() throws {
        let task = try JSONDecoder().decode(AdminTask.self, from: Data(#"{"kind":"npmGlobal","name":"typescript"}"#.utf8))
        XCTAssertEqual(task, AdminTask(kind: .npmGlobal, name: "typescript"))
        XCTAssertThrowsError(try JSONDecoder().decode(AdminTask.self, from: Data(#"{"kind":"shell","name":"rm -rf /"}"#.utf8)))
    }
}

final class AdminPlannerTests: XCTestCase {
    private let tools = AdminTools(brew: "/opt/homebrew/bin/brew", npm: "/usr/local/bin/npm")

    private func plan(_ task: AdminTask, user: String = "lab", tools: AdminTools? = nil) -> AdminPlan? {
        try? AdminPlanner.plan(task, user: user, tools: tools ?? self.tools).get()
    }

    func testMacOSUpdateIsOneFixedCommand() {
        let plan = plan(AdminTask(kind: .macOSUpdate, name: "macOS Sequoia 15.2-24C101"))
        XCTAssertEqual(plan?.steps.map(\.executable), ["/usr/sbin/softwareupdate"])
        XCTAssertEqual(plan?.steps.first?.arguments, ["--install", "macOS Sequoia 15.2-24C101", "--agree-to-license"])
        XCTAssertNil(plan?.sudoWindowUser)
        XCTAssertEqual(plan?.cleanup, [])
    }

    func testAllRecommendedUpdates() {
        let plan = plan(AdminTask(kind: .macOSUpdate, name: AdminTask.allRecommended))
        XCTAssertEqual(plan?.steps.first?.arguments, ["--install", "--recommended", "--agree-to-license"])
        XCTAssertNil(self.plan(AdminTask(kind: .macOSUpdate, name: "*all")))
        XCTAssertFalse(AdminValidation.isMacOSUpdateLabel(AdminTask.allRecommended))
    }

    func testNpmRunsTheLocatedNpmWithItsNode() {
        let plan = plan(AdminTask(kind: .npmGlobal, name: "@anthropic-ai/claude-code"))
        XCTAssertEqual(plan?.steps.first?.executable, "/usr/local/bin/npm")
        XCTAssertEqual(plan?.steps.first?.arguments, ["install", "--global", "@anthropic-ai/claude-code@latest"])
        XCTAssertEqual(plan?.steps.first?.environment["PATH"], "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        XCTAssertNil(plan?.sudoWindowUser)
        XCTAssertNil(self.plan(AdminTask(kind: .npmGlobal, name: "x"), tools: AdminTools(brew: nil, npm: nil)))
    }

    func testCaskRunsHomebrewAsTheUserInsideTheSudoWindow() {
        let plan = plan(AdminTask(kind: .brewCask, name: "some-driver", upgrade: true))
        XCTAssertEqual(plan?.sudoWindowUser, "lab")
        XCTAssertEqual(plan?.steps.first?.executable, "/usr/bin/sudo")
        XCTAssertEqual(Array(plan?.steps.first?.arguments.prefix(5) ?? []), ["-u", "lab", "-H", "--", "/usr/bin/env"])
        XCTAssertEqual(Array(plan?.steps.first?.arguments.suffix(4) ?? []), ["/opt/homebrew/bin/brew", "upgrade", "--cask", "some-driver"])
        XCTAssertEqual(plan?.cleanup.first?.arguments, ["-u", "lab", "--", "/usr/bin/sudo", "-K"])
    }

    func testRefusesBadInput() {
        XCTAssertNil(plan(AdminTask(kind: .brewCask, name: "--force")))
        XCTAssertNil(plan(AdminTask(kind: .brewCask, name: "x"), user: "root\nALL"))
        XCTAssertNil(plan(AdminTask(kind: .macOSUpdate, name: "-a")))
    }

    func testSudoWindowAndSafety() {
        XCTAssertEqual(SudoWindow.contents(user: "lab")?.split(separator: "\n").last, "lab ALL=(root) NOPASSWD: SETENV: ALL")
        XCTAssertNil(SudoWindow.contents(user: "ALL ALL=(ALL) ALL\n#"))
        XCTAssertFalse(SudoWindow.path.split(separator: "/").last!.contains("."))
        XCTAssertTrue(ExecutableSafety.isSafe(ownerUID: 501, mode: 0o755, allowedOwners: [0, 501]))
        XCTAssertFalse(ExecutableSafety.isSafe(ownerUID: 502, mode: 0o755, allowedOwners: [0, 501]))
        XCTAssertFalse(ExecutableSafety.isSafe(ownerUID: 0, mode: 0o775, allowedOwners: [0, 501]))
        XCTAssertFalse(ExecutableSafety.isSafe(ownerUID: 0, mode: 0o757, allowedOwners: [0, 501]))
    }
}

final class AdminWireAndScriptTests: XCTestCase {
    func testLinesRoundTripAndAreCapped() throws {
        var buffer = Data()
        buffer.append(try AdminLine.encode(AdminEvent.progress("Installing")))
        buffer.append(try AdminLine.encode(AdminEvent.finished(AdminResult(ok: true, message: "Installed."))))
        buffer.append(Data("{\"pro".utf8))
        let events = try AdminLine.decodeLines(AdminEvent.self, from: &buffer)
        XCTAssertEqual(events, [.progress("Installing"), .finished(AdminResult(ok: true, message: "Installed."))])
        XCTAssertEqual(buffer, Data("{\"pro".utf8))
        var huge = Data(repeating: 0x41, count: AdminLine.maximumLength + 1)
        XCTAssertThrowsError(try AdminLine.decodeLines(AdminEvent.self, from: &huge))
    }

    func testOutcomes() {
        let update = AdminTask(kind: .macOSUpdate, name: "macOS Sequoia 15.2-24C101")
        XCTAssertEqual(AdminOutcome.success(update, output: "Done.\nPlease restart immediately."), "Installed. The Mac needs a restart to finish.")
        XCTAssertTrue(AdminOutcome.failure(update, output: "Not enough free space… --stdinpass needed for the volume owner").contains("volume owner"))
        XCTAssertTrue(AdminOutcome.failure(AdminTask(kind: .npmGlobal, name: "nope"), output: "npm ERR! code E404").contains("no package"))
    }

    func testShellQuotingSurvivesEverything() {
        XCTAssertEqual(AdminScript.quote("it's"), #"'it'\''s'"#)
        XCTAssertEqual(AdminScript.appleScriptString(#"a "b" \c"#), #""a \"b\" \\c""#)
    }

    func testScriptOpensAndAlwaysClosesTheWindow() throws {
        let plan = try AdminPlanner.plan(AdminTask(kind: .brewCask, name: "some-driver"), user: "lab",
                                         tools: AdminTools(brew: "/opt/homebrew/bin/brew")).get()
        let script = AdminScript.shellScript(plan)
        let lines = script.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines[1].hasPrefix("trap "))
        XCTAssertTrue(lines[1].contains("/bin/rm -f"))
        XCTAssertTrue(lines[1].contains("-K"))
        XCTAssertTrue(script.contains("/usr/sbin/visudo -cqf"))
        XCTAssertTrue(script.contains("'/opt/homebrew/bin/brew' 'install' '--cask' 'some-driver'"))
        let npm = try AdminPlanner.plan(AdminTask(kind: .npmGlobal, name: "typescript"), user: "lab", tools: AdminTools(npm: "/usr/local/bin/npm")).get()
        XCTAssertFalse(AdminScript.shellScript(npm).contains("sudoers"))
        XCTAssertTrue(AdminScript.appleScript(npm, prompt: "Update").hasSuffix("with prompt \"Update\" with administrator privileges"))
    }

    /// The generated script runs under a real shell: the steps run in order, a failure stops it, and the trap still runs.
    func testScriptRunsUnderAShell() throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("admin-\(UUID().uuidString)").path
        let plan = AdminPlan(steps: [AdminStep(executable: "/bin/sh", arguments: ["-c", "echo one >> \(marker); exit 3"],
                                               environment: ["PATH": "/usr/bin:/bin"], timeout: 10, summary: "one"),
                                     AdminStep(executable: "/bin/sh", arguments: ["-c", "echo two >> \(marker)"],
                                               environment: [:], timeout: 10, summary: "two")],
                             sudoWindowUser: nil,
                             cleanup: [AdminStep(executable: "/bin/sh", arguments: ["-c", "echo cleanup >> \(marker)"],
                                                 environment: [:], timeout: 10, summary: "c")])
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", AdminScript.shellScript(plan)]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 3)
        XCTAssertEqual(try String(contentsOfFile: marker, encoding: .utf8), "one\ncleanup\n")
        try? FileManager.default.removeItem(atPath: marker)
    }
}
