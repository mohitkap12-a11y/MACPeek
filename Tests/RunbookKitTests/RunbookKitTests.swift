import XCTest
@testable import RunbookKit

final class RunbookValidationTests: XCTestCase {
    private func request(_ script: String = "echo hi", sha: String? = nil, timeout: Int = 60, name: String = "Hello") -> RunbookRequest {
        RunbookRequest(id: "run-1", runbookID: "rb-1", name: name, shell: .zsh, script: script, sha256: sha, timeout: timeout)
    }

    func testFingerprintIsSHA256OfUTF8() {
        XCTAssertEqual(RunbookFingerprint.of("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(RunbookFingerprint.short("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"), "ba78…15ad")
    }

    func testAcceptsAMatchingScript() {
        XCTAssertNil(RunbookValidation.problem(with: request()))
    }

    func testRefusesAScriptThatDoesNotMatchItsFingerprint() {
        let tampered = request("echo hi", sha: RunbookFingerprint.of("echo bye"))
        XCTAssertEqual(RunbookValidation.problem(with: tampered), "The script does not match its fingerprint, so it was not run.")
    }

    func testRefusesBadLimits() {
        XCTAssertNotNil(RunbookValidation.problem(with: request(timeout: 0)))
        XCTAssertNotNil(RunbookValidation.problem(with: request(timeout: 901)))
        XCTAssertNotNil(RunbookValidation.problem(with: request("   ")))
        XCTAssertNotNil(RunbookValidation.problem(with: request(name: " ")))
        XCTAssertNotNil(RunbookValidation.problem(with: request(String(repeating: "x", count: 64 * 1024 + 1))))
    }

    func testStatusRequestDefaultsToNoOutput() throws {
        let decoded = try JSONDecoder().decode(RunbookStatusRequest.self, from: Data(#"{"id":"a"}"#.utf8))
        XCTAssertEqual(decoded.id, "a")
        XCTAssertFalse(decoded.includeOutput)
    }
}

final class RunbookOutputTests: XCTestCase {
    func testKeepsEverythingUnderTheLimit() {
        var output = RunbookOutput()
        output.append(Data("one\ntwo\n".utf8))
        XCTAssertEqual(output.text, "one\ntwo\n")
        XCTAssertFalse(output.truncated)
        XCTAssertEqual(output.total, 8)
    }

    func testKeepsTheStartAndTheEndOfLongOutput() {
        var output = RunbookOutput()
        output.append(Data("START".utf8))
        output.append(Data(repeating: UInt8(ascii: "x"), count: 2 * RunbookOutput.limit))
        output.append(Data("END".utf8))
        XCTAssertTrue(output.truncated)
        XCTAssertTrue(output.text.hasPrefix("START"))
        XCTAssertTrue(output.text.hasSuffix("END"))
        XCTAssertTrue(output.text.contains("bytes left out"))
        XCTAssertLessThanOrEqual(output.text.utf8.count, RunbookOutput.limit + 100)
    }

    func testTailIsTheLastLines() {
        var output = RunbookOutput()
        output.append(Data((1...40).map(String.init).joined(separator: "\n").utf8))
        XCTAssertEqual(output.tailText.split(separator: "\n").last, "40")
        XCTAssertLessThanOrEqual(output.tailText.split(separator: "\n").count, RunbookOutput.tailLines)
    }
}

/// Answers from a script without running anything.
private struct FakeExecutor: ScriptExecuting {
    var output = "hello\n"
    var end: ScriptEnd = .exited(0)
    var waitsForCancel = false

    func run(_ request: RunbookRequest, output: @escaping @Sendable (Data) async -> Void,
             isCancelled: @escaping @Sendable () async -> Bool) async -> ScriptEnd {
        await output(Data(self.output.utf8))
        if waitsForCancel {
            while !(await isCancelled()) { try? await Task.sleep(nanoseconds: 5_000_000) }
            return .cancelled
        }
        return end
    }
}

private actor LogBox {
    var lines: [String] = []
    func add(_ line: String) { lines.append(line) }
}

final class RunbookRunnerTests: XCTestCase {
    private func request(_ id: String) -> RunbookRequest {
        RunbookRequest(id: id, runbookID: "rb", name: "Mac summary", shell: .zsh, script: "sw_vers", timeout: 30)
    }

    func testRunsAndLogsWithTheFingerprint() async throws {
        let runner = RunbookRunner(executor: FakeExecutor())
        let log = LogBox()
        _ = await runner.start(request("a"), by: "Studio Mac") { event, outcome in await log.add("\(event) → \(outcome)") }
        await runner.idle()
        let statuses = await runner.status(id: "a", includeOutput: true)
        let status = try XCTUnwrap(statuses.first)
        XCTAssertEqual(status.phase, .finished)
        XCTAssertEqual(status.exitCode, 0)
        XCTAssertEqual(status.output, "hello\n")
        XCTAssertEqual(status.startedBy, "Studio Mac")
        let lines = await log.lines
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].hasPrefix("Run runbook “Mac summary” ("))
        XCTAssertTrue(lines[0].contains("Exit 0"))
    }

    func testStatusListLeavesOutTheFullOutput() async throws {
        let runner = RunbookRunner(executor: FakeExecutor())
        _ = await runner.start(request("a"), by: "c") { _, _ in }
        await runner.idle()
        let all = await runner.status()
        let listed = try XCTUnwrap(all.first)
        XCTAssertNil(listed.output)
        XCTAssertEqual(listed.outputTail, "hello\n")
    }

    func testStartingTheSameRunTwiceReturnsTheFirst() async {
        let runner = RunbookRunner(executor: FakeExecutor())
        _ = await runner.start(request("a"), by: "c") { _, _ in }
        _ = await runner.start(request("a"), by: "c") { _, _ in }
        await runner.idle()
        let count = await runner.status().count
        XCTAssertEqual(count, 1)
    }

    func testCancelStopsARunningScript() async throws {
        let runner = RunbookRunner(executor: FakeExecutor(waitsForCancel: true))
        _ = await runner.start(request("a"), by: "c") { _, _ in }
        while await runner.running == nil { try await Task.sleep(nanoseconds: 2_000_000) }
        _ = await runner.cancel(id: "a", reason: "Stopped from test.")
        await runner.idle()
        let statuses = await runner.status(id: "a")
        let status = try XCTUnwrap(statuses.first)
        XCTAssertEqual(status.phase, .cancelled)
        XCTAssertEqual(status.detail, "Stopped from test.")
    }

    func testTimeoutIsReported() async throws {
        let runner = RunbookRunner(executor: FakeExecutor(end: .timedOut))
        _ = await runner.start(request("a"), by: "c") { _, _ in }
        await runner.idle()
        let statuses = await runner.status(id: "a")
        let status = try XCTUnwrap(statuses.first)
        XCTAssertEqual(status.phase, .timedOut)
        XCTAssertEqual(status.summary, "Timed out after 30 s")
    }
}

/// Runs real scripts with the system shell. Skipped where /bin/bash is missing.
final class SystemScriptExecutorTests: XCTestCase {
    private actor Collected {
        var data = Data()
        func add(_ more: Data) { data.append(more) }
    }

    private func run(_ script: String, timeout: Int = 10, cancelAfter: TimeInterval? = nil) async throws -> (ScriptEnd, String) {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: "/bin/bash"))
        let request = RunbookRequest(id: "x", runbookID: "rb", name: "test", shell: .bash, script: script, timeout: timeout)
        let collected = Collected()
        let started = Date()
        let end = await SystemScriptExecutor().run(request, output: { await collected.add($0) }, isCancelled: {
            if let cancelAfter { return Date().timeIntervalSince(started) > cancelAfter }
            return false
        })
        return (end, String(decoding: await collected.data, as: UTF8.self))
    }

    func testCapturesOutputAndExitCode() async throws {
        let (end, output) = try await run("echo out; echo err >&2; exit 3")
        XCTAssertEqual(end, .exited(3))
        XCTAssertTrue(output.contains("out"))
        XCTAssertTrue(output.contains("err"))
    }

    func testRunsWithHomebrewOnThePathAndNoInput() async throws {
        let (end, output) = try await run(#"echo "$PATH"; read line || echo no-input; echo "$MACPEEK_RUNBOOK""#)
        XCTAssertEqual(end, .exited(0))
        XCTAssertTrue(output.contains("/opt/homebrew/bin"))
        XCTAssertTrue(output.contains("no-input"))
        XCTAssertTrue(output.contains("test"))
    }

    func testTimeoutEndsTheScriptAndWhatItStarted() async throws {
        let started = Date()
        let (end, _) = try await run("sleep 30 & sleep 30", timeout: 1)
        XCTAssertEqual(end, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testStopEndsTheScript() async throws {
        let started = Date()
        let (end, _) = try await run("trap '' TERM; sleep 30", timeout: 60, cancelAfter: 0.5)
        XCTAssertEqual(end, .cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testBackgroundChildDoesNotHoldTheRunOpen() async throws {
        let started = Date()
        let (end, output) = try await run("(sleep 30) & echo done")
        XCTAssertEqual(end, .exited(0))
        XCTAssertTrue(output.contains("done"))
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }
}
