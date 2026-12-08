import XCTest
@testable import PeekKit

final class GalleryTests: XCTestCase {
    private func zipFolder(_ folder: URL, to zip: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.currentDirectoryURL = folder.deletingLastPathComponent()
        process.arguments = ["zip", "-qr", zip.path, folder.lastPathComponent]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    /// A built peek, zipped, and its pinned fingerprint as the gallery would publish it.
    private func package() throws -> (zip: URL, sha256: String, root: URL) {
        for tool in ["zip", "unzip"] where !["/usr/bin", "/usr/local/bin", "/bin"].contains(where: {
            FileManager.default.isExecutableFile(atPath: "\($0)/\(tool)")
        }) {
            throw XCTSkip("\(tool) is not installed")
        }
        let root = try temporaryFolder()
        let folder = root.appendingPathComponent("counter", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try makeExamplePeek(in: folder)
        // The fingerprint is of what gets installed: peek.json and the entry.
        let reference = try PeekStore(root: root.appendingPathComponent("reference")).install(from: folder, source: .local)
        let zip = root.appendingPathComponent("counter.zip")
        try zipFolder(folder, to: zip)
        return (zip, reference.record.sha256, root)
    }

    private func entry(download: URL, sha256: String) -> GalleryCatalog.Entry {
        .init(id: "com.example.counter", name: "Counter", version: "1.0.0", author: "Example", summary: "Counts renders.",
              icon: "number", category: .other, download: download.absoluteString, sha256: sha256,
              permissions: PeekPermissions(actions: ["reset"]), widgets: ["counter"], tools: ["echo", "reset"])
    }

    func testCatalogDecodesAndSearches() throws {
        let catalog = GalleryCatalog(peeks: [
            entry(download: URL(string: "https://macpeek.app/plugins/files/a.zip")!, sha256: "ab"),
            .init(id: "com.example.future", name: "Future", version: "1.0.0", author: "X", summary: "Needs a newer MacPeek.",
                  icon: "clock", category: .other, download: "https://macpeek.app/f.zip", sha256: "cd", minimumMacPeek: "9.0"),
        ])
        let decoded = try GalleryCatalog.decode(try JSONEncoder().encode(catalog))
        XCTAssertEqual(decoded, catalog)
        XCTAssertEqual(decoded.search(nil, hostVersion: "1.0").map(\.id), ["com.example.counter"])
        XCTAssertEqual(decoded.search("COUNTS", hostVersion: "1.0").count, 1)
        XCTAssertTrue(decoded.search("nothing", hostVersion: "1.0").isEmpty)
        XCTAssertEqual(decoded.search(nil, hostVersion: "9.1").count, 2)
    }

    func testNewerSchemaIsRefused() {
        let data = Data(#"{"schema": 99, "peeks": []}"#.utf8)
        XCTAssertThrowsError(try GalleryCatalog.decode(data)) { XCTAssertEqual($0 as? GalleryError, .newerSchema(99)) }
    }

    func testInstallVerifiesPinnedHash() async throws {
        let (zip, sha, root) = try package()
        let store = PeekStore(root: root.appendingPathComponent("store"))
        let client = GalleryClient(catalogURL: root.appendingPathComponent("catalog.json"))
        let peek = try await client.install(entry(download: zip, sha256: sha), into: store)
        XCTAssertTrue(peek.record.verified)
        XCTAssertEqual(peek.record.source, .gallery)
        XCTAssertTrue(peek.needsApproval, "a gallery peek still asks for review")
    }

    func testInstallRefusesTamperedPackage() async throws {
        let (zip, _, root) = try package()
        let store = PeekStore(root: root.appendingPathComponent("store"))
        let client = GalleryClient()
        do {
            _ = try await client.install(entry(download: zip, sha256: String(repeating: "0", count: 64)), into: store)
            XCTFail("expected a hash mismatch")
        } catch let error as PeekStoreError {
            guard case .hashMismatch = error else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(store.installed().isEmpty)
    }

    func testInstallRefusesWrongID() async throws {
        let (zip, sha, root) = try package()
        var wrong = entry(download: zip, sha256: sha)
        wrong.id = "com.example.other"
        do {
            _ = try await GalleryClient().install(wrong, into: PeekStore(root: root.appendingPathComponent("store")))
            XCTFail("expected a refusal")
        } catch let error as GalleryError {
            guard case .badPackage = error else { return XCTFail("\(error)") }
        }
    }

    func testOnlyHTTPSDownloads() async {
        do {
            _ = try await GalleryClient.download(URL(string: "http://example.com/x.zip")!)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? GalleryError, .download("only https downloads are allowed"))
        }
    }
}
