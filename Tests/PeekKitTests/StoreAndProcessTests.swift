import XCTest
@testable import PeekKit

/// The built `macpeek-example-peek` executable, next to the test bundle.
func examplePeekURL() -> URL {
    var directory = Bundle(for: StoreTests.self).bundleURL
    for _ in 0..<3 {
        let candidate = directory.appendingPathComponent("macpeek-example-peek")
        if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        directory.deleteLastPathComponent()
    }
    return directory.appendingPathComponent("macpeek-example-peek")
}

func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("peekkit-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A peek folder with the example executable as its entry.
func makeExamplePeek(in folder: URL, id: String = "com.example.counter", version: String = "1.0.0",
                     permissions: PeekPermissions = PeekPermissions()) throws -> PeekManifest {
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("bin"), withIntermediateDirectories: true)
    let binary = folder.appendingPathComponent("bin/counter")
    if FileManager.default.fileExists(atPath: binary.path) { try FileManager.default.removeItem(at: binary) }
    try FileManager.default.copyItem(at: examplePeekURL(), to: binary)
    var permissions = permissions
    permissions.actions = ["reset"]
    let manifest = PeekManifest(id: id, name: "Counter", version: version, summary: "Counts renders.", icon: "number",
                                category: .other, entry: "bin/counter", permissions: permissions,
                                widgets: [.init(id: "counter", title: "Counter", sizes: [.s, .m])],
                                tools: [.init(name: "echo", description: "Echo a message.", inputSchema: ["type": "object", "properties": ["message": ["type": "string"]]]),
                                        .init(name: "reset", description: "Reset the counter.", destructive: true),
                                        .init(name: "fail", description: "Always fails.")])
    try manifest.encoded().write(to: folder.appendingPathComponent("peek.json"))
    return manifest
}

final class StoreTests: XCTestCase {
    func testInstallApproveUpdateUninstall() throws {
        let source = try temporaryFolder(), root = try temporaryFolder()
        _ = try makeExamplePeek(in: source, permissions: PeekPermissions(commands: ["brew"]))
        let store = PeekStore(root: root)

        var peek = try store.install(from: source, source: .local)
        XCTAssertTrue(peek.needsApproval)
        XCTAssertFalse(peek.record.verified)
        XCTAssertThrowsError(try store.setEnabled(peek.id, true))
        peek = try store.approve(peek.id)
        XCTAssertTrue(peek.isRunnable)
        XCTAssertTrue(store.isIntact(peek))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: peek.entryURL!.path))

        // Same permissions: stays on after an update.
        _ = try makeExamplePeek(in: source, version: "1.1.0", permissions: PeekPermissions(commands: ["brew"]))
        peek = try store.install(from: source, source: .local)
        XCTAssertTrue(peek.isRunnable)
        XCTAssertEqual(peek.manifest.version, "1.1.0")

        // Asks for more: off until approved again.
        _ = try makeExamplePeek(in: source, version: "1.2.0", permissions: PeekPermissions(commands: ["brew"], network: ["api.github.com"]))
        peek = try store.install(from: source, source: .local)
        XCTAssertFalse(peek.isRunnable)
        XCTAssertEqual(peek.pendingPermissions.network, ["api.github.com"])
        peek = try store.approve(peek.id)
        XCTAssertTrue(peek.isRunnable)

        XCTAssertEqual(store.installed().map(\.id), ["com.example.counter"])
        try store.uninstall(peek.id)
        XCTAssertEqual(store.installed(), [])
    }

    func testGalleryInstallIsHashPinned() throws {
        let source = try temporaryFolder(), root = try temporaryFolder()
        _ = try makeExamplePeek(in: source)
        let store = PeekStore(root: root)
        XCTAssertThrowsError(try store.install(from: source, source: .gallery, expectedSHA256: String(repeating: "0", count: 64))) { error in
            guard case PeekStoreError.hashMismatch = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(store.installed(), [])

        // The fingerprint of exactly what gets installed (peek.json + entry).
        let staged = try temporaryFolder()
        try FileManager.default.createDirectory(at: staged.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source.appendingPathComponent("peek.json"), to: staged.appendingPathComponent("peek.json"))
        try FileManager.default.copyItem(at: source.appendingPathComponent("bin/counter"), to: staged.appendingPathComponent("bin/counter"))
        let pinned = try PeekHash.sha256(folder: staged)
        let peek = try store.install(from: source, source: .gallery, expectedSHA256: pinned.uppercased())
        XCTAssertTrue(peek.record.verified)
        XCTAssertEqual(peek.record.sha256, pinned)
    }

    func testInvalidPeekIsRefused() throws {
        let source = try temporaryFolder()
        var manifest = try makeExamplePeek(in: source)
        manifest.entry = "bin/missing"
        try manifest.encoded().write(to: source.appendingPathComponent("peek.json"))
        XCTAssertThrowsError(try PeekStore(root: try temporaryFolder()).install(from: source, source: .local))
    }

    func testHashIgnoresBuildFolderAndIsStable() throws {
        let folder = try temporaryFolder()
        try Data("a".utf8).write(to: folder.appendingPathComponent("a.txt"))
        let first = try PeekHash.sha256(folder: folder)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(".build"), withIntermediateDirectories: true)
        try Data("junk".utf8).write(to: folder.appendingPathComponent(".build/x"))
        XCTAssertEqual(try PeekHash.sha256(folder: folder), first)
        try Data("b".utf8).write(to: folder.appendingPathComponent("a.txt"))
        XCTAssertNotEqual(try PeekHash.sha256(folder: folder), first)
        XCTAssertEqual(PeekHash.sha256(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

final class ProcessTests: XCTestCase {
    func testTalksToAPeekBuiltWithTheKit() async throws {
        let folder = try temporaryFolder()
        let process = PeekProcess(configuration: .init(executable: examplePeekURL(), dataFolder: folder.appendingPathComponent("data"),
                                                       peekID: "com.example.counter", hostVersion: "1.0.0"))
        try await process.start()
        XCTAssertTrue(process.isRunning)

        let small = try await process.render(widget: "counter", size: .s, surface: .home)
        XCTAssertEqual(small, [.stat(.init(title: "Renders", value: "1"))])
        let medium = try await process.render(widget: "counter", size: .m, surface: .home)
        XCTAssertEqual(medium.count, 2)
        XCTAssertEqual(medium[1].referencedTools, ["reset"])

        // Concurrent requests are matched by id.
        async let a = process.tool("echo", arguments: ["message": "one"])
        async let b = process.tool("echo", arguments: ["message": "two"])
        let (first, second) = try await (a, b)
        XCTAssertEqual(first.text, "Echo: one")
        XCTAssertEqual(second.data?["message"], "two")

        let failed = try await process.tool("fail", arguments: [:])
        XCTAssertEqual(failed.isError, true)
        XCTAssertEqual(failed.text, "It failed on purpose")

        do {
            _ = try await process.render(widget: "nope", size: .m, surface: .home)
            XCTFail("expected an error")
        } catch let error as RPCError {
            XCTAssertEqual(error.code, RPCError.invalidParams)
        }

        await process.stop()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(process.isRunning)
        do {
            _ = try await process.render(widget: "counter", size: .s, surface: .home)
            XCTFail("expected unavailable")
        } catch let error as RPCError {
            XCTAssertEqual(error.code, RPCError.unavailable)
        }
    }

    func testTimesOutWhenThePeekHangs() async throws {
        let folder = try temporaryFolder()
        let script = folder.appendingPathComponent("hang.sh")
        try "#!/bin/sh\nwhile read line; do :; done\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let process = PeekProcess(configuration: .init(executable: script, dataFolder: folder, peekID: "hang", hostVersion: "1"))
        do {
            try await process.start(timeout: 0.5)
            XCTFail("expected a timeout")
        } catch let error as RPCError {
            XCTAssertEqual(error.code, RPCError.timedOut)
        }
        process.terminate()
    }

    func testEnvironmentIsScrubbed() {
        let environment = PeekProcess.environment(peekID: "x", dataFolder: URL(fileURLWithPath: "/tmp/x"), hostVersion: "1")
        XCTAssertEqual(environment["MACPEEK_PEEK_ID"], "x")
        XCTAssertNil(environment["AWS_SECRET_ACCESS_KEY"])
        XCTAssertNil(environment["SSH_AUTH_SOCK"])
    }

    func testSandboxProfile() throws {
        var manifest = PeekManifest(id: "a.b", name: "A", version: "1.0.0", summary: "s", icon: "x", category: .other, entry: "bin/a")
        var profile = PeekSandbox.profile(for: manifest, dataFolder: URL(fileURLWithPath: "/data/a.b"), peekFolder: URL(fileURLWithPath: "/peeks/a.b"))
        XCTAssertTrue(profile.contains("(deny network-outbound)"))
        XCTAssertTrue(profile.contains("(subpath \"/data/a.b\")"))
        manifest.permissions.network = ["api.github.com"]
        profile = PeekSandbox.profile(for: manifest, dataFolder: URL(fileURLWithPath: "/data/a.b"), peekFolder: URL(fileURLWithPath: "/peeks/a.b"))
        XCTAssertFalse(profile.contains("(deny network-outbound)"))
    }
}

final class ScaffoldTests: XCTestCase {
    func testScaffoldWritesAValidPeek() throws {
        let folder = try temporaryFolder().appendingPathComponent("brew")
        let options = PeekScaffold.Options(id: "com.you.brew-outdated", summary: "Outdated Homebrew packages.")
        XCTAssertEqual(options.name, "Brew Outdated")
        XCTAssertEqual(options.targetName, "BrewOutdated")
        let files = try PeekScaffold.write(options, to: folder)
        XCTAssertTrue(files.contains("Sources/BrewOutdated/main.swift"))
        XCTAssertTrue(files.contains("AGENTS.md"))
        let (manifest, issues) = try PeekStore(root: try temporaryFolder()).inspect(folder: folder)
        XCTAssertEqual(manifest.entry, "bin/BrewOutdated")
        // Not built yet: only the entry is missing.
        XCTAssertEqual(issues.filter { $0.severity == .error }.map(\.field), ["entry"])
        XCTAssertThrowsError(try PeekScaffold.write(options, to: folder))
        XCTAssertThrowsError(try PeekScaffold.files(.init(id: "Bad Id")))
    }

    func testEmbeddedKitMatchesTheSource() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MacPeekPluginKit/MacPeekPluginKit.swift")
        XCTAssertEqual(PeekScaffold.pluginKitSource + "\n", try String(contentsOf: source, encoding: .utf8),
                       "Run scripts/embed-pluginkit.sh")
    }
}

final class HostTests: XCTestCase {
    func testRendersOnlyApprovedPeeksAndRunsTools() async throws {
        let source = try temporaryFolder(), root = try temporaryFolder()
        _ = try makeExamplePeek(in: source)
        let store = PeekStore(root: root)
        try store.install(from: source, source: .local)
        let host = PeekHost(store: store, dataRoot: try temporaryFolder(), hostVersion: "1.0.0", sandbox: false)

        var rendered = await host.render(peek: "com.example.counter", widget: "counter", size: .s)
        XCTAssertNotNil(rendered.error)
        XCTAssertTrue(rendered.cards.isEmpty)

        try store.approve("com.example.counter")
        rendered = await host.render(peek: "com.example.counter", widget: "counter", size: .s)
        XCTAssertNil(rendered.error)
        XCTAssertEqual(rendered.cards.first?.plainText, "Renders: 1")
        let result = try await host.tool(peek: "com.example.counter", name: "echo", arguments: ["message": "hi"])
        XCTAssertEqual(result.text, "Echo: hi")
        let running = await host.runningPeeks
        XCTAssertEqual(running, ["com.example.counter"])
        await host.reap(idle: -1)
        let afterReap = await host.runningPeeks
        XCTAssertEqual(afterReap, [])
    }

    func testPreviewRendersEveryWidgetSize() async throws {
        let source = try temporaryFolder()
        _ = try makeExamplePeek(in: source)
        let results = try await PeekHost.preview(folder: source, hostVersion: "1")
        XCTAssertEqual(results.map(\.size), [.s, .m])
        XCTAssertTrue(results.allSatisfy { $0.error == nil }, "\(results)")
    }
}
