import XCTest
import CPUPeekKit
import MacPeekCore
import RemoteProtocol
@testable import AgentServiceKit

final class AgentCommandTests: XCTestCase {
    func testParsesEveryCommand() throws {
        XCTAssertEqual(try AgentCommand.parse([]), .help(topic: nil))
        XCTAssertEqual(try AgentCommand.parse(["run"]), .run)
        XCTAssertEqual(try AgentCommand.parse(["login"]), .login(name: nil))
        XCTAssertEqual(try AgentCommand.parse(["login", "--name", "Lab 3"]), .login(name: "Lab 3"))
        XCTAssertEqual(try AgentCommand.parse(["login", "--name=Bench 12"]), .login(name: "Bench 12"))
        XCTAssertEqual(try AgentCommand.parse(["logout"]), .logout(forget: false))
        XCTAssertEqual(try AgentCommand.parse(["reset"]), .logout(forget: true))
        XCTAssertEqual(try AgentCommand.parse(["status", "--json"]), .status(json: true))
        XCTAssertEqual(try AgentCommand.parse(["config"]), .config(json: false))
        XCTAssertEqual(try AgentCommand.parse(["set", "actions", "on"]), .set(key: .actions, value: "on"))
        XCTAssertEqual(try AgentCommand.parse(["set", "auto-update", "off"]), .set(key: .autoUpdate, value: "off"))
        XCTAssertEqual(try AgentCommand.parse(["enable-actions"]), .set(key: .actions, value: "on"))
        XCTAssertEqual(try AgentCommand.parse(["install", "--user", "labadmin"]), .install(user: "labadmin"))
        XCTAssertEqual(try AgentCommand.parse(["uninstall", "--purge"]), .uninstall(purge: true))
        XCTAssertEqual(try AgentCommand.parse(["logs", "-f", "-n", "50"]), .logs(follow: true, lines: 50))
        XCTAssertEqual(try AgentCommand.parse(["logs"]), .logs(follow: false, lines: 100))
        XCTAssertEqual(try AgentCommand.parse(["doctor"]), .doctor(json: false))
        XCTAssertEqual(try AgentCommand.parse(["update", "--check"]), .update(checkOnly: true, auto: false))
        XCTAssertEqual(try AgentCommand.parse(["update", "--auto"]), .update(checkOnly: false, auto: true))
        XCTAssertEqual(try AgentCommand.parse(["--version"]), .version)
        XCTAssertEqual(try AgentCommand.parse(["login", "--help"]), .help(topic: "login"))
        XCTAssertEqual(try AgentCommand.parse(["help", "set"]), .help(topic: "set"))
    }

    func testRejectsMistakes() {
        XCTAssertThrowsError(try AgentCommand.parse(["frobnicate"]))
        XCTAssertThrowsError(try AgentCommand.parse(["set", "actions"]))
        XCTAssertThrowsError(try AgentCommand.parse(["set", "colour", "blue"]))
        XCTAssertThrowsError(try AgentCommand.parse(["status", "--yaml"]))
        XCTAssertThrowsError(try AgentCommand.parse(["login", "--name"]))
        XCTAssertThrowsError(try AgentCommand.parse(["logs", "-n", "zero"]))
        XCTAssertThrowsError(try AgentCommand.parse(["start", "now"]))
    }

    func testOnlyReadingCommandsWorkWithoutSudo() {
        XCTAssertFalse(AgentCommand.status(json: false).needsRoot)
        XCTAssertFalse(AgentCommand.doctor(json: false).needsRoot)
        XCTAssertFalse(AgentCommand.update(checkOnly: true, auto: false).needsRoot)
        XCTAssertTrue(AgentCommand.update(checkOnly: false, auto: false).needsRoot)
        XCTAssertTrue(AgentCommand.login(name: nil).needsRoot)
        XCTAssertTrue(AgentCommand.set(key: .actions, value: "on").needsRoot)
    }

    func testHelpNamesEverySetting() {
        let help = AgentCommand.helpText("set", version: "1.0.0")
        for key in AgentConfig.Key.allCases { XCTAssertTrue(help.contains(key.rawValue), key.rawValue) }
        XCTAssertTrue(AgentCommand.helpText(nil, version: "1.2.3").contains("macpeek-agent 1.2.3"))
    }
}

final class AgentConfigTests: XCTestCase {
    func testDefaultsAreSafe() {
        let config = AgentConfig()
        XCTAssertFalse(config.allowActions)
        XCTAssertFalse(config.allowInstalls)
        XCTAssertEqual(config.tunnels, .off)
        XCTAssertTrue(config.remoteSettings.isEnabled)
        XCTAssertTrue(config.allowFromAnywhere)
    }

    func testSetChangesSettings() throws {
        var config = AgentConfig()
        try config.set(.actions, to: "on")
        try config.set(.installs, to: "yes")
        try config.set(.anywhere, to: "off")
        try config.set(.tunnels, to: "22,3000, 5432")
        try config.set(.name, to: "  Lab 3 · Bench 12 ")
        XCTAssertTrue(config.allowActions)
        XCTAssertTrue(config.allowInstalls)
        XCTAssertFalse(config.allowFromAnywhere)
        XCTAssertEqual(config.tunnels, TunnelPolicy(mode: .sshAndPorts, ports: [3000, 5432]))
        XCTAssertEqual(config.name, "Lab 3 · Bench 12")
        XCTAssertEqual(try config.set(.role, to: "view"), .viewOnly)
        XCTAssertEqual(try config.set(.role, to: "act"), .viewAndAct)
        try config.set(.name, to: "")
        XCTAssertNil(config.name)
    }

    func testTunnelValues() throws {
        XCTAssertEqual(try AgentConfig.tunnelPolicy("off"), .off)
        XCTAssertEqual(try AgentConfig.tunnelPolicy("ssh"), .sshOnly)
        XCTAssertEqual(try AgentConfig.tunnelPolicy("22"), .sshOnly)
        XCTAssertEqual(try AgentConfig.tunnelPolicy("any").mode, .anyPort)
        XCTAssertThrowsError(try AgentConfig.tunnelPolicy("70000"))
        XCTAssertThrowsError(try AgentConfig.tunnelPolicy("web"))
        XCTAssertEqual(AgentConfig.describe(TunnelPolicy(mode: .sshAndPorts, ports: [8080])), "ssh,8080")
    }

    func testRejectsBadValues() {
        var config = AgentConfig()
        XCTAssertThrowsError(try config.set(.actions, to: "maybe"))
        XCTAssertThrowsError(try config.set(.role, to: "admin"))
        XCTAssertThrowsError(try config.set(.name, to: String(repeating: "x", count: 65)))
    }

    func testRoundTripsAndOlderFilesLoad() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var config = AgentConfig(name: "Bench", user: "lab")
        try config.set(.tunnels, to: "any")
        let url = dir.appendingPathComponent("agent.json")
        try config.save(to: url)
        XCTAssertEqual(try AgentConfig.load(from: url), config)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        try Data(#"{"allowActions":true}"#.utf8).write(to: url)
        let old = try AgentConfig.load(from: url)
        XCTAssertTrue(old.allowActions)
        XCTAssertTrue(old.history)
        XCTAssertEqual(try AgentConfig.load(from: dir.appendingPathComponent("missing.json")), AgentConfig())
    }
}

final class FileIdentityStoreTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testKeepsTheKeyOnTheSameMac() throws {
        let url = dir.appendingPathComponent("identity.json")
        let first = try FileIdentityStore(url: url, hardwareID: { "HW-1" }).loadOrCreate(name: "Mac")
        XCTAssertTrue(first.created)
        let second = try FileIdentityStore(url: url, hardwareID: { "HW-1" }).loadOrCreate(name: "Mac")
        XCTAssertFalse(second.created)
        XCTAssertEqual(first.identity.privateKeyData, second.identity.privateKeyData)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
    }

    func testAClonedImageGetsItsOwnKey() throws {
        let url = dir.appendingPathComponent("identity.json")
        let master = try FileIdentityStore(url: url, hardwareID: { "MASTER" }).loadOrCreate(name: "Mac")
        var dropped = false
        let clone = try FileIdentityStore(url: url, hardwareID: { "CLONE" }).loadOrCreate(name: "Mac") { dropped = true }
        XCTAssertTrue(clone.replacedCopiedIdentity)
        XCTAssertTrue(dropped)
        XCTAssertNotEqual(master.identity.privateKeyData, clone.identity.privateKeyData)
    }

    func testDeleteAndExisting() throws {
        let store = FileIdentityStore(url: dir.appendingPathComponent("identity.json"), hardwareID: { nil })
        XCTAssertNil(store.existing(name: "Mac"))
        let made = try store.loadOrCreate(name: "Mac")
        XCTAssertEqual(store.existing(name: "Mac")?.privateKeyData, made.identity.privateKeyData)
        try store.delete()
        XCTAssertFalse(store.exists)
    }
}

final class LaunchdJobTests: XCTestCase {
    func testPlistRunsAsTheAdminAtBoot() {
        let paths = AgentPaths(dataDirectory: "/d", logDirectory: "/l")
        let plist = LaunchdJob.plist(paths: paths, user: "labadmin")
        XCTAssertTrue(plist.contains("<string>app.macpeek.agent</string>"))
        XCTAssertTrue(plist.contains("<key>RunAtLoad</key><true/>"))
        XCTAssertTrue(plist.contains("<key>KeepAlive</key><true/>"))
        XCTAssertTrue(plist.contains("<string>/usr/local/bin/macpeek-agent</string>"))
        XCTAssertTrue(plist.contains("<string>/l/agent.log</string>"))
        XCTAssertEqual(LaunchdJob.user(inPlist: plist), "labadmin")
        let data = Data(plist.utf8)
        XCTAssertNoThrow(try PropertyListSerialization.propertyList(from: data, format: nil))
        let updater = LaunchdJob.updaterPlist(paths: paths, hour: 30)
        XCTAssertTrue(updater.contains("<integer>23</integer>"))
        XCTAssertNoThrow(try PropertyListSerialization.propertyList(from: Data(updater.utf8), format: nil))
        XCTAssertTrue(LaunchdJob.updaterPlist(paths: paths, hour: 3, minute: 42).contains("<key>Minute</key><integer>42</integer>"))
        XCTAssertTrue(LaunchdJob.updaterPlist(paths: paths, hour: 3, minute: 99).contains("<key>Minute</key><integer>59</integer>"))
        XCTAssertEqual(LaunchdJob.updaterPlistPath(paths), "/Library/LaunchDaemons/app.macpeek.agent.updater.plist")
    }

    func testUserNames() {
        XCTAssertTrue(LaunchdJob.isValidUser("lab.admin_2"))
        XCTAssertFalse(LaunchdJob.isValidUser("-rf"))
        XCTAssertFalse(LaunchdJob.isValidUser("a b"))
        XCTAssertFalse(LaunchdJob.isValidUser("x</string>"))
    }

    func testPathsFollowTheEnvironment() {
        XCTAssertEqual(AgentPaths.standard(environment: [:]).dataDirectory, "/Library/Application Support/MacPeek Agent")
        let dev = AgentPaths.standard(environment: ["MACPEEK_AGENT_HOME": "/tmp/agent"])
        XCTAssertEqual(dev.logFile, "/tmp/agent/logs/agent.log")
        XCTAssertEqual(dev.configFile.path, "/tmp/agent/agent.json")
    }
}

final class StatusAndDoctorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func status(updated: TimeInterval = -5, relay: String = "connected") -> AgentStatus {
        AgentStatus(version: "1.0.0", pid: 42, startedAt: now.addingTimeInterval(-3700), updatedAt: now.addingTimeInterval(updated),
                    name: "Bench 12", fingerprint: "7f3a 91c2 0be8 44d1", listener: "listening", port: 50123, relay: relay,
                    account: "lab@example.edu", workspaceID: "w1", connectedConsoles: 2, openTunnels: 1)
    }

    func testStatusText() {
        let text = StatusReport.text(.init(installed: true, serviceLoaded: true, status: status(), account: "lab@example.edu",
                                           name: "Bench 12", fingerprint: "7f3a 91c2 0be8 44d1", now: now))
        XCTAssertTrue(text.contains("running · pid 42 · up 1h 1m"), text)
        XCTAssertTrue(text.contains("listening · port 50123"))
        XCTAssertTrue(text.contains("2 connected · 1 tunnels open"))
        let stale = StatusReport.text(.init(installed: true, serviceLoaded: false, status: status(updated: -600), account: nil,
                                            name: "Bench 12", fingerprint: nil, now: now))
        XCTAssertTrue(stale.contains("stopped"))
        XCTAssertTrue(stale.contains("not added (sudo macpeek-agent login)"))
    }

    func testStatusFileRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = status()
        try original.save(to: url)
        let loaded = AgentStatus.load(from: url)
        XCTAssertEqual(loaded?.fingerprint, original.fingerprint)
        XCTAssertEqual(loaded?.updatedAt.timeIntervalSince1970 ?? 0, original.updatedAt.timeIntervalSince1970, accuracy: 1)
    }

    private func facts(_ change: (inout AgentDoctor.Facts) -> Void = { _ in }) -> AgentDoctor.Facts {
        var f = AgentDoctor.Facts(binaryInstalled: true, jobInstalled: true, serviceLoaded: true, status: status(), jobUser: "lab",
                                  dataFolderPrivate: true, identityExists: true, inAccount: true, allowFromAnywhere: true,
                                  serviceReachable: true, appAgentAlsoOn: false, latestVersion: "1.0.0", version: "1.0.0", now: now)
        change(&f)
        return f
    }

    func testHealthyInstallHasNoProblems() {
        let checks = AgentDoctor.checks(facts())
        XCTAssertTrue(checks.allSatisfy { $0.level == .ok }, AgentDoctor.text(checks))
    }

    func testDoctorSaysWhatToFix() {
        let checks = AgentDoctor.checks(facts {
            $0.inAccount = false
            $0.jobUser = "root"
            $0.appAgentAlsoOn = true
            $0.latestVersion = "1.1.0"
            $0.serviceReachable = false
        })
        let text = AgentDoctor.text(checks)
        XCTAssertTrue(text.contains("sudo macpeek-agent login"))
        XCTAssertTrue(text.contains("runs as root"))
        XCTAssertTrue(text.contains("appears twice"))
        XCTAssertTrue(text.contains("1.1.0 is available"))
        XCTAssertTrue(text.contains("api.macpeekapp.com"))
        let stopped = AgentDoctor.checks(facts { $0.serviceLoaded = false })
        XCTAssertTrue(stopped.contains { $0.title == "Stopped" && $0.fix == "sudo macpeek-agent start" })
    }

    func testVersionOrder() {
        XCTAssertTrue(VersionOrder.isNewer("1.4.10", than: "1.4.9"))
        XCTAssertTrue(VersionOrder.isNewer("v2.0.0", than: "1.9.9"))
        XCTAssertTrue(VersionOrder.isNewer("1.0.0", than: "1.0.0-beta.2"))
        XCTAssertTrue(VersionOrder.isNewer("1.0.0-beta.10", than: "1.0.0-beta.9"))
        XCTAssertFalse(VersionOrder.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(VersionOrder.isNewer("1.0.0-beta.1", than: "1.0.0"))
    }
}

final class HeadlessVitalsTests: XCTestCase {
    private func readers(busy: @escaping @Sendable () -> UInt32) -> HeadlessVitals.Readers {
        HeadlessVitals.Readers(
            cpu: { let b = busy(); return CPUSnapshot(cores: [CoreTicks(user: b, system: 0, idle: b, nice: 0)], loadAverage: [], thermal: nil) },
            memory: { throw RemoteError(.unavailable, "none") },
            counters: { [] },
            processes: { ProcessUsageSnapshot(usages: [], unreadable: 0) },
            sensors: { nil })
    }

    func testRecordsHistoryAndRespectsOff() async throws {
        final class Counter: @unchecked Sendable { var n: UInt32 = 0 }
        let counter = Counter()
        let vitals = HeadlessVitals(readers: readers { counter.n += 500; return counter.n }, historyFile: nil, alertsFile: nil,
                                    history: true, alerts: false)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        for i in 0..<4 { await vitals.tick(now: t0.addingTimeInterval(Double(i) * 10)) }
        let points = try await vitals.points(since: .distantPast, maximumCount: 100)
        XCTAssertFalse(points.isEmpty)
        XCTAssertTrue(points.contains { $0.cpu != nil }, "\(points)")
        do {
            _ = try await vitals.recentAlerts()
            XCTFail("alerts are off")
        } catch HeadlessVitalsError.off {}
        await vitals.configure(history: false, alerts: true)
        do {
            _ = try await vitals.points(since: .distantPast, maximumCount: 10)
            XCTFail("history is off")
        } catch HeadlessVitalsError.off {}
        let alerts = try await vitals.recentAlerts()
        XCTAssertEqual(alerts, [])
    }
}
