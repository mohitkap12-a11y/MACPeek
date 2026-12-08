import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The MacPeek gallery: reviewed peeks, each pinned to the SHA-256 of the package that was reviewed. Published at
/// https://macpeek.app/plugins/catalog.json from the macpeek-plugins repository.
public struct GalleryCatalog: Codable, Equatable, Sendable {
    public static let defaultURL = URL(string: "https://macpeek.app/plugins/catalog.json")!
    public static let currentSchema = 1

    public var schema: Int
    public var updated: String?
    public var peeks: [Entry]

    public init(schema: Int = GalleryCatalog.currentSchema, updated: String? = nil, peeks: [Entry]) {
        self.schema = schema
        self.updated = updated
        self.peeks = peeks
    }

    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var version: String
        public var author: String
        public var summary: String
        public var icon: String
        public var category: PeekManifest.Category
        /// The source repository (shown on the gallery page).
        public var source: String?
        /// A zip of the built peek folder (peek.json, the universal binary, Resources).
        public var download: String
        /// `PeekHash.sha256(folder:)` of that folder, as reviewed. Installs that don't match are refused.
        public var sha256: String
        public var permissions: PeekPermissions
        public var widgets: [String]
        public var tools: [String]
        public var minimumMacPeek: String?

        public init(id: String, name: String, version: String, author: String, summary: String, icon: String,
                    category: PeekManifest.Category, source: String? = nil, download: String, sha256: String,
                    permissions: PeekPermissions = PeekPermissions(), widgets: [String] = [], tools: [String] = [],
                    minimumMacPeek: String? = nil) {
            self.id = id; self.name = name; self.version = version; self.author = author; self.summary = summary
            self.icon = icon; self.category = category; self.source = source; self.download = download; self.sha256 = sha256
            self.permissions = permissions; self.widgets = widgets; self.tools = tools; self.minimumMacPeek = minimumMacPeek
        }
    }

    public static func decode(_ data: Data) throws -> GalleryCatalog {
        let catalog = try JSONDecoder().decode(GalleryCatalog.self, from: data)
        guard catalog.schema <= currentSchema else { throw GalleryError.newerSchema(catalog.schema) }
        return catalog
    }

    /// Entries this MacPeek can run, matching `query` (name, summary, author or id).
    public func search(_ query: String?, hostVersion: String) -> [Entry] {
        let q = query?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return peeks.filter { entry in
            if let minimum = entry.minimumMacPeek, PeekValidator.compareVersions(hostVersion, minimum) == .orderedAscending { return false }
            guard !q.isEmpty else { return true }
            return [entry.id, entry.name, entry.summary, entry.author].contains { $0.lowercased().contains(q) }
        }
    }

    public func entry(_ id: String) -> Entry? { peeks.first { $0.id == id } }
}

public enum GalleryError: Error, Equatable, LocalizedError {
    case newerSchema(Int)
    case notInGallery(String)
    case download(String)
    case unpack(String)
    case badPackage(String)

    public var errorDescription: String? {
        switch self {
        case .newerSchema(let schema): return "The gallery uses a newer format (\(schema)). Update MacPeek to browse it."
        case .notInGallery(let id): return "\(id) is not in the MacPeek gallery."
        case .download(let message): return "Could not download the peek: \(message)"
        case .unpack(let message): return "Could not unpack the peek: \(message)"
        case .badPackage(let message): return "The package is not a peek: \(message)"
        }
    }
}

/// Fetches the catalog and installs gallery peeks: download, unpack, check the pinned SHA-256, install as Verified.
public struct GalleryClient: Sendable {
    public var catalogURL: URL
    /// Fetches a URL; tests replace it.
    public var fetch: @Sendable (URL) async throws -> Data

    public init(catalogURL: URL = GalleryCatalog.defaultURL,
                fetch: @escaping @Sendable (URL) async throws -> Data = GalleryClient.download) {
        self.catalogURL = catalogURL
        self.fetch = fetch
    }

    public static let download: @Sendable (URL) async throws -> Data = { url in
        guard url.scheme == "https" || url.isFileURL else { throw GalleryError.download("only https downloads are allowed") }
        if url.isFileURL { return try Data(contentsOf: url) }
        return try await withCheckedThrowingContinuation { continuation in
            URLSession.shared.dataTask(with: url) { data, response, error in
                if let error { return continuation.resume(throwing: GalleryError.download(error.localizedDescription)) }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return continuation.resume(throwing: GalleryError.download("the server answered \(http.statusCode)"))
                }
                continuation.resume(returning: data ?? Data())
            }.resume()
        }
    }

    public func catalog() async throws -> GalleryCatalog {
        try GalleryCatalog.decode(try await fetch(catalogURL))
    }

    /// Installs `entry` into `store`. Returns the installed peek (off until the person reviews its permissions).
    public func install(_ entry: GalleryCatalog.Entry, into store: PeekStore) async throws -> InstalledPeek {
        guard let url = URL(string: entry.download) else { throw GalleryError.download("bad URL") }
        let data = try await fetch(url)
        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("macpeek-gallery-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: work) }
        let zip = work.appendingPathComponent("peek.zip")
        try data.write(to: zip)
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        try Self.unzip(zip, to: unpacked)
        let folder = try Self.peekFolder(in: unpacked)
        let manifest = try store.inspect(folder: folder).manifest
        guard manifest.id == entry.id else { throw GalleryError.badPackage("it is \(manifest.id), not \(entry.id)") }
        return try store.install(from: folder, source: .gallery, expectedSHA256: entry.sha256)
    }

    /// The folder holding peek.json: the top of the archive or its single subfolder.
    static func peekFolder(in root: URL) throws -> URL {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: root.appendingPathComponent("peek.json").path) { return root }
        let children = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))?
            .filter { !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent != "__MACOSX" } ?? []
        if children.count == 1, fileManager.fileExists(atPath: children[0].appendingPathComponent("peek.json").path) {
            return children[0]
        }
        throw GalleryError.badPackage("no peek.json")
    }

    static func unzip(_ zip: URL, to destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let process = Process()
        #if os(macOS)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, destination.path]
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["unzip", "-q", zip.path, "-d", destination.path]
        #endif
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw GalleryError.unpack(error.localizedDescription) }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw GalleryError.unpack("the archive is damaged") }
    }
}
