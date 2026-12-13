import XCTest
@testable import AgentServiceKit
import PrivilegedOpsKit

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [String] = []
    func add(_ event: String) { lock.lock(); _events.append(event); lock.unlock() }
    var events: [String] { lock.lock(); defer { lock.unlock() }; return _events }
}

private func executor(_ recorder: Recorder, policy: AdminPolicy? = AdminPolicy(enabled: true, user: "lab"),
                      status: Int32 = 0, output: String = "", window: String? = nil) -> AdminExecutor {
    AdminExecutor(policy: { policy },
                  tools: { AdminTools(brew: "/opt/homebrew/bin/brew", npm: "/usr/local/bin/npm") },
                  openSudoWindow: { recorder.add("open \($0)"); return window },
                  closeSudoWindow: { recorder.add("close") },
                  runStep: { step, _ in
                      recorder.add("run \(step.executable) \(step.arguments.last ?? "")")
                      return .init(status: step.arguments.last == "-K" ? 0 : status, output: output)
                  })
}

final class AdminExecutorTests: XCTestCase {
    private let cask = AdminRequest(task: AdminTask(kind: .brewCask, name: "some-driver"), requestedBy: "test")

    func testOffMeansNothingRuns() {
        let recorder = Recorder()
        for policy in [nil, AdminPolicy(enabled: false, user: "lab")] {
            let result = executor(recorder, policy: policy).perform(cask, emit: { _ in }, isCancelled: { false })
            XCTAssertEqual(result, .failed(AdminExecutor.turnedOff))
        }
        XCTAssertEqual(recorder.events, [])
    }

    func testCaskOpensTheWindowAndAlwaysClosesIt() {
        let recorder = Recorder()
        let ok = executor(recorder).perform(cask, emit: { _ in }, isCancelled: { false })
        XCTAssertEqual(ok, AdminResult(ok: true, message: "Installed."))
        XCTAssertEqual(recorder.events, ["open lab", "run /usr/bin/sudo some-driver", "close", "run /usr/bin/sudo -K"])

        let failing = Recorder()
        let failed = executor(failing, status: 1, output: "Error: No cask with this name").perform(cask, emit: { _ in }, isCancelled: { false })
        XCTAssertEqual(failed.message, "Homebrew has no cask named some-driver.")
        XCTAssertEqual(failing.events.suffix(2), ["close", "run /usr/bin/sudo -K"])
    }

    func testAWindowThatCannotOpenRunsNothing() {
        let recorder = Recorder()
        let result = executor(recorder, window: "visudo rejected it").perform(cask, emit: { _ in }, isCancelled: { false })
        XCTAssertFalse(result.ok)
        XCTAssertEqual(recorder.events, ["open lab"])
    }

    func testOtherTasksNeedNoWindowAndBadRequestsAreRefused() {
        let recorder = Recorder()
        let update = AdminRequest(task: AdminTask(kind: .macOSUpdate, name: "Safari18.2"), requestedBy: "t")
        XCTAssertTrue(executor(recorder).perform(update, emit: { _ in }, isCancelled: { false }).ok)
        XCTAssertEqual(recorder.events, ["run /usr/sbin/softwareupdate --agree-to-license"])
        let bad = AdminRequest(task: AdminTask(kind: .macOSUpdate, name: "-a"), requestedBy: "t")
        XCTAssertFalse(executor(recorder).perform(bad, emit: { _ in }, isCancelled: { false }).ok)
        let future = AdminRequest(version: 9, task: update.task, requestedBy: "t")
        XCTAssertFalse(executor(recorder).perform(future, emit: { _ in }, isCancelled: { false }).ok)
        XCTAssertEqual(recorder.events.count, 1)
    }

    func testCancelledBeforeAStepRunsNothing() {
        let recorder = Recorder()
        let result = executor(recorder).perform(cask, emit: { _ in }, isCancelled: { true })
        XCTAssertEqual(result.message, "Cancelled.")
        XCTAssertEqual(recorder.events, ["open lab", "close", "run /usr/bin/sudo -K"])
    }
}

/// The real socket, server and client, on this machine (Linux in CI).
final class AdminSocketTests: XCTestCase {
    private func start(authorize: @escaping @Sendable (Int32) -> String? = { _ in nil },
                       runStep: @escaping @Sendable (AdminStep, @escaping @Sendable () -> Bool) -> AdminExecutor.StepOutcome)
        throws -> (AdminSocketServer, SocketAdminRunner, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("adm-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let socket = folder.appendingPathComponent("s.sock").path
        let policyFile = folder.appendingPathComponent("policy.json")
        try AdminPolicy(enabled: true, user: "lab").encoded().write(to: policyFile)
        let executor = AdminExecutor(policy: { AdminPolicy(enabled: true, user: "lab") },
                                     tools: { AdminTools(npm: "/usr/local/bin/npm") },
                                     openSudoWindow: { _ in nil }, closeSudoWindow: {}, runStep: runStep)
        let server = AdminSocketServer(path: socket, ownerUID: getuid(), authorize: authorize, executor: executor)
        try server.bind()
        Thread.detachNewThread { server.serve() }
        return (server, SocketAdminRunner(socketPath: socket, policyFile: policyFile), folder)
    }

    func testRoundTripWithProgress() async throws {
        let (server, client, folder) = try start { _, _ in .init(status: 0, output: "added 1 package") }
        defer { server.stop(); try? FileManager.default.removeItem(at: folder) }
        let available = await client.isAvailable()
        XCTAssertTrue(available)
        let lines = Recorder()
        let result = await client.run(AdminTask(kind: .npmGlobal, name: "typescript"), requestedBy: "test") { lines.add($0) }
        XCTAssertEqual(result, AdminResult(ok: true, message: "Installed typescript@latest."))
        XCTAssertEqual(lines.events, ["Installing with npm"])
    }

    func testRefusedPeersGetAnAnswerAndNothingRuns() async throws {
        let ran = Recorder()
        let (server, client, folder) = try start(authorize: { _ in "not the agent" }) { _, _ in ran.add("ran"); return .init(status: 0, output: "") }
        defer { server.stop(); try? FileManager.default.removeItem(at: folder) }
        let result = await client.run(AdminTask(kind: .npmGlobal, name: "typescript"), requestedBy: "test") { _ in }
        XCTAssertEqual(result, .failed("Refused: not the agent"))
        XCTAssertEqual(ran.events, [])
    }

    func testCancellingTheTaskStopsTheStep() async throws {
        let stopped = Recorder()
        let (server, client, folder) = try start { _, isCancelled in
            let deadline = Date().addingTimeInterval(10)
            while !isCancelled(), Date() < deadline { usleep(20_000) }
            stopped.add(isCancelled() ? "cancelled" : "timed out")
            return .init(status: 15, output: "")
        }
        defer { server.stop(); try? FileManager.default.removeItem(at: folder) }
        let task = Task { await client.run(AdminTask(kind: .npmGlobal, name: "typescript"), requestedBy: "test") { _ in } }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        let result = await task.value
        XCTAssertFalse(result.ok)
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(stopped.events, ["cancelled"])
    }

    func testNoHelperIsAPlainAnswer() async {
        let client = SocketAdminRunner(socketPath: "/nonexistent/admin.sock", policyFile: URL(fileURLWithPath: "/nonexistent/p.json"))
        let available = await client.isAvailable()
        XCTAssertFalse(available)
        let result = await client.run(AdminTask(kind: .npmGlobal, name: "x"), requestedBy: "t") { _ in }
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.message.contains("admin helper isn't running"))
    }
}

final class AdminSettingsTests: XCTestCase {
    func testSettingCommandAndJob() throws {
        var config = AgentConfig()
        XCTAssertFalse(config.allowAdminInstalls)
        try config.set(.adminInstalls, to: "on")
        XCTAssertTrue(config.allowAdminInstalls)
        XCTAssertFalse(config.remoteSettings.adminInstallsEffective)
        config.allowActions = true
        config.allowInstalls = true
        XCTAssertTrue(config.remoteSettings.adminInstallsEffective)
        XCTAssertEqual(config.describe(role: nil).first { $0.0 == "admin-installs" }?.1, "on")
        // Files from older agents have no key: off.
        let old = try JSONDecoder().decode(AgentConfig.self, from: Data(#"{"allowActions":true,"allowInstalls":true}"#.utf8))
        XCTAssertFalse(old.allowAdminInstalls)
        XCTAssertEqual(try AgentCommand.parse(["set", "admin-installs", "on"]), .set(key: .adminInstalls, value: "on"))
        XCTAssertEqual(try AgentCommand.parse(["admin-helper"]), .adminHelper)
        XCTAssertTrue(AgentCommand.adminHelper.needsRoot)

        let paths = AgentPaths.standard(environment: [:])
        XCTAssertEqual(paths.adminPolicyFile.path, "/Library/Application Support/MacPeek Agent Admin/policy.json")
        XCTAssertFalse(paths.adminPolicyFile.path.hasPrefix(paths.dataDirectory + "/"))
        XCTAssertEqual(LaunchdJob.adminPlistPath(paths), "/Library/LaunchDaemons/app.macpeek.agent.admin.plist")
        let plist = LaunchdJob.adminPlist(paths: paths)
        XCTAssertTrue(plist.contains("<string>admin-helper</string>"))
        XCTAssertFalse(plist.contains("UserName"))
        let dev = AgentPaths.standard(environment: ["MACPEEK_AGENT_HOME": "/tmp/agent"])
        XCTAssertEqual(dev.adminSocket, "/tmp/agent/admin.sock")
    }
}
