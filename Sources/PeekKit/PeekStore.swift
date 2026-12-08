import Foundation

/// Where an installed peek came from.
public enum PeekSource: String, Codable, Sendable {
    /// Installed from a folder on this Mac (an agent or `macpeek peek install`).
    case local
    /// Installed from the MacPeek gallery, checked against its pinned SHA-256.
    case gallery
}

/// What MacPeek remembers about an installed third-party peek.
public struct PeekRecord: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// The permissions the person approved. A newer version asking for more stays off until approved again.
    public var approved: PeekPermissions?
    public var approvedVersion: String?
    public var source: PeekSource
    /// Fingerprint of the installed folder at install time.
    public var sha256: String
    /// True only for gallery installs whose archive matched the catalog's pinned hash.
    public var verified: Bool
    public var installedAt: Date

    public init(enabled: Bool, approved: PeekPermissions?, approvedVersion: String?, source: PeekSource, sha256: String,
                verified: Bool, installedAt: Date) {
        self.enabled = enabled; self.approved = approved; self.approvedVersion = approvedVersion; self.source = source
        self.sha256 = sha256; self.verified = verified; self.installedAt = installedAt
    }
}

public struct InstalledPeek: Equatable, Sendable, Identifiable {
    public var manifest: PeekManifest
    public var record: PeekRecord
    public var folder: URL

    public var id: String { manifest.id }
    /// Permissions asked for but not approved.
    public var pendingPermissions: PeekPermissions {
        (record.approved ?? PeekPermissions()).added(in: manifest.permissions)
    }
    /// Whether the person still has to review permissions before it can run.
    public var needsApproval: Bool { record.approved == nil || !pendingPermissions.isEmpty }
    public var isRunnable: Bool { record.enabled && !needsApproval }
    public var entryURL: URL? { manifest.entry.map { folder.appendingPathComponent($0) } }
}

public enum PeekStoreError: Error, Equatable, LocalizedError {
    case invalidManifest([String])
    case hashMismatch(expected: String, actual: String)
    case notInstalled(String)
    case needsApproval(String)
    case olderVersion(installed: String, offered: String)

    public var errorDescription: String? {
        switch self {
        case .invalidManifest(let issues): return "The peek is not valid:\n" + issues.joined(separator: "\n")
        case .hashMismatch(let expected, let actual):
            return "The download does not match the gallery's fingerprint (expected \(expected.prefix(12))…, got \(actual.prefix(12))…). Nothing was installed."
        case .notInstalled(let id): return "\(id) is not installed."
        case .needsApproval(let id): return "Review \(id)'s permissions before turning it on."
        case .olderVersion(let installed, let offered): return "Version \(installed) is installed; \(offered) is older."
        }
    }
}

/// Installed peeks: `<root>/<id>/` holds each peek's files, `<root>/state.json` what was approved and enabled.
/// Default root: `~/Library/Application Support/MacPeek/Peeks`.
public final class PeekStore: @unchecked Sendable {
    public let root: URL
    private let lock = NSLock()
    private let now: @Sendable () -> Date
    private let validator: PeekValidator

    private struct State: Codable { var peeks: [String: PeekRecord] = [:] }

    public init(root: URL = PeekStore.defaultRoot, validator: PeekValidator = PeekValidator(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.root = root
        self.validator = validator
        self.now = now
    }

    public static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("MacPeek/Peeks", isDirectory: true)
    }

    private var stateURL: URL { root.appendingPathComponent("state.json") }

    private func loadState() -> State {
        guard let data = try? Data(contentsOf: stateURL) else { return State() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(State.self, from: data)) ?? State()
    }

    private func save(_ state: State) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: stateURL, options: .atomic)
    }

    /// Every installed peek whose manifest still reads, by name.
    public func installed() -> [InstalledPeek] {
        lock.lock(); defer { lock.unlock() }
        let state = loadState()
        return state.peeks.compactMap { id, record in
            let folder = root.appendingPathComponent(id, isDirectory: true)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("peek.json")),
                  let manifest = try? PeekManifest.decode(data), manifest.id == id else { return nil }
            return InstalledPeek(manifest: manifest, record: record, folder: folder)
        }
        .sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
    }

    public func peek(_ id: String) -> InstalledPeek? { installed().first { $0.id == id } }

    /// Reads and validates `peek.json` in `folder` without installing anything.
    public func inspect(folder: URL) throws -> (manifest: PeekManifest, issues: [PeekValidator.Issue]) {
        let manifest = try PeekManifest.decode(Data(contentsOf: folder.appendingPathComponent("peek.json")))
        return (manifest, validator.validate(manifest, folder: folder))
    }

    /// Copies the peek in `folder` (its `peek.json`, its entry and its `Resources` folder, if any) into the store.
    /// An update keeps the earlier approval; anything new it asks for leaves it off until approved again.
    /// `expectedSHA256` pins a gallery package: the folder's fingerprint must match.
    @discardableResult
    public func install(from folder: URL, source: PeekSource, expectedSHA256: String? = nil) throws -> InstalledPeek {
        let (manifest, issues) = try inspect(folder: folder)
        let errors = issues.filter { $0.severity == .error }
        guard errors.isEmpty else { throw PeekStoreError.invalidManifest(errors.map(\.description)) }

        let staging = root.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }
        var relativePaths = ["peek.json"]
        if let entry = manifest.entry { relativePaths.append(entry) }
        for relative in relativePaths {
            let destination = staging.appendingPathComponent(relative)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: folder.appendingPathComponent(relative), to: destination)
        }
        let resources = folder.appendingPathComponent("Resources", isDirectory: true)
        if fileManager.fileExists(atPath: resources.path) {
            try fileManager.copyItem(at: resources, to: staging.appendingPathComponent("Resources"))
        }
        let fingerprint = try PeekHash.sha256(folder: staging)
        if let expectedSHA256, expectedSHA256.lowercased() != fingerprint {
            throw PeekStoreError.hashMismatch(expected: expectedSHA256.lowercased(), actual: fingerprint)
        }

        lock.lock(); defer { lock.unlock() }
        var state = loadState()
        let previous = state.peeks[manifest.id]
        let destination = root.appendingPathComponent(manifest.id, isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
        try fileManager.moveItem(at: staging, to: destination)

        let approved = previous?.approved
        let stillCovered = approved?.covers(manifest.permissions) ?? false
        let record = PeekRecord(enabled: (previous?.enabled ?? false) && stillCovered, approved: approved,
                                approvedVersion: previous?.approvedVersion, source: source, sha256: fingerprint,
                                verified: source == .gallery && expectedSHA256 != nil, installedAt: now())
        state.peeks[manifest.id] = record
        try save(state)
        return InstalledPeek(manifest: manifest, record: record, folder: destination)
    }

    /// Approves what the installed version asks for and turns it on.
    @discardableResult
    public func approve(_ id: String) throws -> InstalledPeek {
        guard let peek = peek(id) else { throw PeekStoreError.notInstalled(id) }
        return try update(id) { record in
            record.approved = peek.manifest.permissions
            record.approvedVersion = peek.manifest.version
            record.enabled = true
        }
    }

    @discardableResult
    public func setEnabled(_ id: String, _ enabled: Bool) throws -> InstalledPeek {
        guard let peek = peek(id) else { throw PeekStoreError.notInstalled(id) }
        if enabled && peek.needsApproval { throw PeekStoreError.needsApproval(id) }
        return try update(id) { $0.enabled = enabled }
    }

    public func uninstall(_ id: String) throws {
        lock.lock(); defer { lock.unlock() }
        var state = loadState()
        guard state.peeks.removeValue(forKey: id) != nil else { throw PeekStoreError.notInstalled(id) }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
        try save(state)
    }

    /// Whether an installed peek's files still match what was installed (nothing edited them since).
    public func isIntact(_ peek: InstalledPeek) -> Bool {
        (try? PeekHash.sha256(folder: peek.folder)) == peek.record.sha256
    }

    private func update(_ id: String, _ change: (inout PeekRecord) -> Void) throws -> InstalledPeek {
        lock.lock()
        var state = loadState()
        guard var record = state.peeks[id] else { lock.unlock(); throw PeekStoreError.notInstalled(id) }
        change(&record)
        state.peeks[id] = record
        do { try save(state) } catch { lock.unlock(); throw error }
        lock.unlock()
        guard let peek = peek(id) else { throw PeekStoreError.notInstalled(id) }
        return peek
    }
}
