import XCTest
import CPUPeekKit
import MemoryPeekKit
@testable import VitalsKit

final class IncidentTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_766_600_000)
    private let gb: UInt64 = 1 << 30
    private var folder: URL!
    private var reports: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("incidents-" + UUID().uuidString)
        folder = base.appendingPathComponent("incidents")
        reports = base.appendingPathComponent("DiagnosticReports")
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    private final class Machine: @unchecked Sendable {
        var processes: [IncidentProcess] = []
        var boot: Date
        var shutdowns: [Date] = []
        init(boot: Date) { self.boot = boot }
    }

    private func recorder(_ machine: Machine) -> IncidentRecorder {
        IncidentRecorder(sources: .init(processes: { machine.processes }, reports: CrashReportFolders(folders: [reports]),
                                        bootTime: { machine.boot }, shutdowns: { machine.shutdowns }, physicalMemoryBytes: 48 << 30),
                         folder: folder)
    }

    private func write(_ text: String, _ name: String, at date: Date) throws {
        let url = reports.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    /// Offers a sample every 20 s from `from` for `minutes`; returns the time after the last one.
    @discardableResult
    private func run(_ recorder: IncidentRecorder, from: Date, minutes: Double, _ make: (Double) -> VitalsSample = { _ in VitalsSample(time: Date()) },
                     processes: ((Double) -> Void)? = nil) async -> Date {
        var time = from
        for step in 0..<Int(minutes * 3) {
            processes?(Double(step) / 3)
            var sample = make(Double(step) / 3)
            sample.time = time
            await recorder.offer(sample)
            time += 20
        }
        return time
    }

    private func calm(_: Double) -> VitalsSample { VitalsSample(time: t0, cpu: 0.1, pressure: .normal, swapUsedBytes: 0, power: 8) }

    // MARK: Spikes

    func testMemorySpikeKeepsBeforeAndAfterAndNamesTheApp() async throws {
        let machine = Machine(boot: t0 - 86_400), recorder = recorder(machine)
        await recorder.configure(isOn: true, includesReports: true, now: t0)
        func apps(_ xcode: UInt64?) -> [IncidentProcess] {
            (xcode.map { [IncidentProcess(name: "Xcode", path: "/Applications/Xcode.app/Contents/MacOS/Xcode", cpuPercent: 20, memoryBytes: $0 / 2),
                          IncidentProcess(name: "swift-frontend", path: "/Applications/Xcode.app/Contents/Developer/Toolchains/bin/swift-frontend", cpuPercent: 300, memoryBytes: $0 / 2)] } ?? [])
                + [IncidentProcess(name: "Google Chrome Helper (Renderer)", cpuPercent: 4, memoryBytes: 2 << 30),
                   IncidentProcess(name: "Google Chrome", cpuPercent: 4, memoryBytes: 1 << 30)]
        }
        machine.processes = apps(6 * gb)
        var time = await run(recorder, from: t0, minutes: 12, calm)
        // Grows for 9 minutes, critical from the 6th.
        time = await run(recorder, from: time, minutes: 9, { m in
            VitalsSample(time: self.t0, cpu: 0.4, pressure: m >= 6 ? .critical : .normal, swapUsedBytes: m >= 6 ? UInt64(m - 6) * 2 * self.gb : 0)
        }, processes: { m in machine.processes = apps(6 * self.gb + UInt64(m * 3.5) * self.gb) })
        var open = await recorder.incidents()
        XCTAssertEqual(open.count, 1)
        XCTAssertNil(open[0].end)
        machine.processes = apps(nil)
        time = await run(recorder, from: time, minutes: 7, calm)

        open = await recorder.incidents()
        XCTAssertEqual(open.count, 1, "one episode, though swap grew too")
        let listed = open[0]
        XCTAssertEqual(listed.kind, .memory)
        XCTAssertTrue(listed.isCritical)
        XCTAssertTrue(listed.samples.isEmpty)
        XCTAssertEqual(listed.title, "Memory ran out")
        XCTAssertEqual(listed.app, "Xcode")
        XCTAssertEqual(listed.headline, "Xcode took most of it.")
        XCTAssertTrue(listed.explanation.contains("quit"), listed.explanation)
        XCTAssertTrue(listed.explanation.contains("to swap"), listed.explanation)
        let stored = await recorder.incident(listed.id)
        let full = try XCTUnwrap(stored)
        XCTAssertGreaterThanOrEqual(full.start.timeIntervalSince(try XCTUnwrap(full.samples.first).time), 9 * 60)
        XCTAssertEqual(try XCTUnwrap(full.samples.last).time.timeIntervalSince(try XCTUnwrap(full.end)), 300, accuracy: 25)
        XCTAssertEqual(full.samples[0].app("Google Chrome")?.memoryBytes, 3 << 30, "helpers count with their app")
        XCTAssertNil(full.samples[0].app("swift-frontend"), "the compiler inside Xcode.app counts as Xcode")
    }

    func testAShortDipDoesNotSplitAnEpisode() async {
        let recorder = recorder(Machine(boot: t0 - 86_400))
        await recorder.configure(isOn: true, includesReports: false, now: t0)
        func hot(_ hot: Bool) -> (Double) -> VitalsSample { { _ in VitalsSample(time: self.t0, cpu: 0.3, temperature: 101, thermal: hot ? .serious : .nominal) } }
        var time = await run(recorder, from: t0, minutes: 2, hot(true))
        time = await run(recorder, from: time, minutes: 3, hot(false))
        time = await run(recorder, from: time, minutes: 2, hot(true))
        await run(recorder, from: time, minutes: 8, hot(false))
        let all = await recorder.incidents()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0].kind, .heat)
        XCTAssertEqual(all[0].end?.timeIntervalSince(all[0].start) ?? 0, 7 * 60, accuracy: 30)
    }

    func testCPUNeedsFiveMinutesAndIsNotListedAgainWithinAnHour() async {
        let machine = Machine(boot: t0 - 86_400), recorder = recorder(machine)
        machine.processes = [IncidentProcess(name: "kernel_task", cpuPercent: 900, memoryBytes: gb), IncidentProcess(name: "ffmpeg", cpuPercent: 640, memoryBytes: gb)]
        await recorder.configure(isOn: true, includesReports: false, now: t0)
        func busy(_: Double) -> VitalsSample { VitalsSample(time: t0, cpu: 0.97) }
        var time = await run(recorder, from: t0, minutes: 4, busy)
        time = await run(recorder, from: time, minutes: 5, calm)
        var all = await recorder.incidents()
        XCTAssertEqual(all.count, 0)
        for _ in 0..<2 {
            time = await run(recorder, from: time, minutes: 8, busy)
            time = await run(recorder, from: time, minutes: 12, calm)
        }
        all = await recorder.incidents()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0].app, "ffmpeg")
        XCTAssertEqual(all[0].detail, "ffmpeg used 640% on average for 8 minutes")
    }

    func testPowerIsComparedWithTheUsualDraw() async {
        let machine = Machine(boot: t0 - 86_400), recorder = recorder(machine)
        machine.processes = [IncidentProcess(name: "ffmpeg", cpuPercent: 500, memoryBytes: gb)]
        await recorder.configure(isOn: true, includesReports: false, now: t0)
        var time = await run(recorder, from: t0, minutes: 10, calm)
        time = await run(recorder, from: time, minutes: 22, { _ in VitalsSample(time: self.t0, cpu: 0.6, power: 74) })
        await run(recorder, from: time, minutes: 8, calm)
        let all = await recorder.incidents()
        XCTAssertEqual(all.map(\.kind), [.power])
        XCTAssertEqual(all.first?.detail, "74 W for 22 minutes. ffmpeg was the busiest app")
        XCTAssertTrue(all.first?.explanation.contains("up from 8 W") ?? false, all.first?.explanation ?? "")
    }

    func testSleepEndsAnEpisodeAtTheLastSample() async {
        let recorder = recorder(Machine(boot: t0 - 86_400))
        await recorder.configure(isOn: true, includesReports: false, now: t0)
        let time = await run(recorder, from: t0, minutes: 2, { _ in VitalsSample(time: self.t0, pressure: .critical) })
        await run(recorder, from: time + 3_600, minutes: 1, calm)
        let all = await recorder.incidents()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0].end, time - 20)
    }

    // MARK: Restarts

    private static let panic = """
    {"bug_type":"210","timestamp":"2025-12-24 02:50:41.00 +0000","os_version":"macOS 26.2"}
    {"panicString":"panic(cpu 4 caller 0xfffffe002b1c8f54): userspace watchdog timeout: no successful checkins from WindowServer in 120 seconds\\nservice returned not alive @watchdog.c:12\\nPanicked task 0xfffffe1b2f0a5678: 3456 pages, 4 threads: pid 123: watchdogd\\n"}
    """

    func testPanicIsReadAfterTheRestart() async throws {
        let machine = Machine(boot: t0 - 6 * 86_400)
        machine.processes = [IncidentProcess(name: "WindowServer", cpuPercent: 212, memoryBytes: 3 * gb)]
        let first = recorder(machine)
        await first.configure(isOn: true, includesReports: true, now: t0)
        let down = await run(first, from: t0, minutes: 15, calm)
        // No stop: the Mac just went down.
        machine.boot = down + 240
        let second = recorder(machine)
        await second.configure(isOn: true, includesReports: true, now: down + 270)
        var all = await second.incidents()
        XCTAssertEqual(all.map(\.title), ["Stopped without shutting down"])
        let id = all[0].id
        // macOS writes the panic report a little later.
        try write(Self.panic, "panic-full-2025-12-24.panic.ips", at: down + 300)
        await run(second, from: down + 280, minutes: 7, calm)
        all = await second.incidents()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0].id, id)
        XCTAssertEqual(all[0].title, "Restarted after a kernel panic")
        XCTAssertEqual(all[0].detail, "Down for 4 minutes. WindowServer was at 212% CPU just before")
        XCTAssertEqual(all[0].report?.reason, "userspace watchdog timeout: no successful checkins from WindowServer in 120 seconds")
        XCTAssertEqual(all[0].report?.process, "watchdogd")
        XCTAssertEqual(all[0].headline, "The part of macOS that draws the screen stopped answering for 2 minutes, so macOS restarted the Mac.")
        XCTAssertEqual(all[0].previousBoot, t0 - 6 * 86_400)
        let stored = await second.incident(id)
        let full = try XCTUnwrap(stored)
        XCTAssertEqual(full.samples.first.map { full.start.timeIntervalSince($0.time) } ?? 0, 600, accuracy: 25)
        XCTAssertTrue(full.samples.contains { $0.time > machine.boot })
        let text = await second.reportText(id)
        XCTAssertTrue(text?.contains("panicString") ?? false)
    }

    func testAProperRestartIsNoIncident() async {
        let machine = Machine(boot: t0 - 86_400)
        let first = recorder(machine)
        await first.configure(isOn: true, includesReports: true, now: t0)
        var time = await run(first, from: t0, minutes: 2, calm)
        await first.stop(now: time)
        machine.boot = time + 60
        let second = recorder(machine)
        await second.configure(isOn: true, includesReports: true, now: time + 90)
        time = await run(second, from: time + 100, minutes: 2, calm)
        // MacPeek had crashed before this one, so it wrote no stop; macOS's own log knows the Mac was shut down properly.
        machine.boot = time + 7_200
        machine.shutdowns = [time + 7_100]
        let third = recorder(machine)
        await third.configure(isOn: true, includesReports: true, now: time + 7_300)
        let all = await third.incidents()
        XCTAssertEqual(all, [])
    }

    func testMacPeekStartingAgainWithoutARestartIsNoIncident() async {
        let machine = Machine(boot: t0 - 86_400)
        let first = recorder(machine)
        await first.configure(isOn: true, includesReports: true, now: t0)
        let time = await run(first, from: t0, minutes: 2, { _ in VitalsSample(time: self.t0, pressure: .critical) })
        let second = recorder(machine)
        await second.configure(isOn: true, includesReports: true, now: time)
        let all = await second.incidents()
        XCTAssertEqual(all.map(\.kind), [.memory])
        XCTAssertEqual(all[0].end, time - 20, "what was still going on is closed at its last sample")
    }

    // MARK: Crashes

    private func crash(_ app: String, at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSS Z"
        return """
        {"app_name":"\(app)","timestamp":"\(formatter.string(from: date))","bug_type":"309"}
        {"procName":"\(app)","captureTime":"\(formatter.string(from: date))","exception":{"type":"EXC_BAD_ACCESS","signal":"SIGSEGV"},"termination":{"namespace":"SIGNAL","indicator":"Segmentation fault: 11"}}
        """
    }

    func testCrashesAreFoundAndCounted() async throws {
        let recorder = recorder(Machine(boot: t0 - 86_400))
        try write(crash("Old", at: t0 - 500), "Old-1.ips", at: t0 - 500)
        await recorder.configure(isOn: true, includesReports: true, now: t0)
        var time = await run(recorder, from: t0, minutes: 5, calm)
        try write(crash("Docker Desktop", at: time - 5), "Docker-1.ips", at: time - 4)
        try write(#"{"app_name":"Finder","bug_type":"288"}"#, "Finder.hang.ips", at: time - 4)
        time = await run(recorder, from: time, minutes: 7, calm)
        try write(crash("Docker Desktop", at: time - 5), "Docker-2.ips", at: time - 4)
        await run(recorder, from: time, minutes: 2, calm)
        let all = await recorder.incidents()
        XCTAssertEqual(all.map(\.title), ["Docker Desktop crashed"])
        XCTAssertEqual(all[0].count, 2)
        XCTAssertEqual(all[0].detail, "It used memory it should not have, a bug in the app. 2 times within an hour")
        XCTAssertEqual(all[0].report?.reason, "EXC_BAD_ACCESS (SIGSEGV): Segmentation fault: 11")
        XCTAssertEqual(all[0].explanation, "It crashed 2 times within an hour. Just before, CPU was at 10% and memory pressure was normal.")
        await recorder.configure(isOn: true, includesReports: false, now: time)
        let text = await recorder.reportText(all[0].id)
        XCTAssertNil(text, "no report leaves the Mac once reports are off")
    }

    func testOnlyPlainNamesInTheFoldersAreRead() throws {
        try write("secret", "a.ips", at: t0)
        try Data("outside".utf8).write(to: reports.deletingLastPathComponent().appendingPathComponent("b.ips"))
        let folders = CrashReportFolders(folders: [reports])
        XCTAssertEqual(folders.text(of: "a.ips"), "secret")
        XCTAssertNil(folders.text(of: "../b.ips"))
        XCTAssertNil(folders.text(of: ".."))
        XCTAssertNil(folders.text(of: ""))
    }

    func testOlderTextReports() throws {
        let found = try XCTUnwrap(CrashReportParser.parse(Data("""
        Process:               node [4242]
        Date/Time:             2025-12-24 08:24:03.123 +0000
        Exception Type:        EXC_CRASH (SIGABRT)
        """.utf8), fileName: "node.crash", modified: t0))
        XCTAssertEqual(found.report.process, "node")
        XCTAssertEqual(found.report.plainWords, "It stopped itself after an error it could not handle")
        XCTAssertEqual(found.time, CrashReportParser.date("2025-12-24 08:24:03 +0000"))
        XCTAssertNil(CrashReportParser.parse(Data("not json".utf8), fileName: "x.ips", modified: t0))
    }

    // MARK: Keeping

    func testDeleteAllAndRetention() async {
        let store = IncidentStore(folder: folder)
        for i in 0..<IncidentRecorder.maximumIncidents + 5 { store.save(Incident(kind: .cpu, start: t0 - Double(i) * 60, end: t0 - Double(i) * 60)) }
        store.save(Incident(kind: .restart, start: t0 - 20 * 86_400, end: t0 - 20 * 86_400))
        store.save(Incident(kind: .restart, start: t0 - 31 * 86_400, end: t0 - 31 * 86_400))
        let recorder = recorder(Machine(boot: t0 - 86_400))
        await recorder.configure(isOn: true, includesReports: true, now: t0)
        let all = await recorder.incidents()
        XCTAssertEqual(all.count, IncidentRecorder.maximumIncidents)
        XCTAssertEqual(all.filter { $0.kind == .restart }.count, 1, "spikes make room first; older than 30 days goes")
        await recorder.deleteAll()
        let usage = await recorder.usage()
        XCTAssertEqual(usage.count, 0)
        XCTAssertEqual(usage.bytes, 0)
    }

    func testLongEpisodesAreThinnedAndKeepTheirEnds() {
        var incident = Incident(kind: .cpu, start: t0)
        for i in 0..<1_000 { incident.append(IncidentSample(time: t0 + Double(i) * 20)) }
        XCTAssertLessThanOrEqual(incident.samples.count, Incident.maximumSamples)
        XCTAssertEqual(incident.samples.first?.time, t0)
        XCTAssertEqual(incident.samples.last?.time, t0 + 999 * 20)
    }

    func testRecentFileIsPrivateAndSurvivesACutLine() async throws {
        let recorder = recorder(Machine(boot: t0 - 86_400))
        await recorder.configure(isOn: true, includesReports: true, now: t0)
        await run(recorder, from: t0, minutes: 40, calm)
        let file = folder.appendingPathComponent("recent.jsonl")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        var data = try Data(contentsOf: file)
        data.append(Data(#"{"sample":{"time":17"#.utf8))
        try data.write(to: file)
        let recent = IncidentStore(folder: folder).loadRecent()
        XCTAssertEqual(recent.samples.last?.time, t0 + 40 * 60 - 20)
        XCTAssertLessThanOrEqual(recent.samples.count, IncidentStore.maximumLines + 1)
    }

    func testShutdownLog() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 9))!
        let dates = ShutdownLog.parse("""
        shutdown time                              Fri Jan  2 08:10
        reboot time                                Fri Jan  2 08:11
        shutdown  ~                         Wed Dec 31 23:05

        wtmp begins Mon Dec  1 09:00
        """, now: now, calendar: calendar)
        XCTAssertEqual(dates, [calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 8, minute: 10))!,
                               calendar.date(from: DateComponents(year: 2025, month: 12, day: 31, hour: 23, minute: 5))!])
    }
}
