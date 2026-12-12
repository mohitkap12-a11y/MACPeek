import Foundation
import RemoteAgent
import RemoteCrypto

/// The headless agent's long-term identity key, in `identity.json` (0600, in a 0700 folder owned by the agent's user).
///
/// A LaunchDaemon has no login Keychain, so the key is a file, as with SSH host keys. Like the app's Keychain item it is
/// saved with the hardware UUID it was made on: a key found on other hardware (a cloned disk image, a restore onto a new
/// Mac, a lab master image) was copied, and this Mac makes its own, so cloned Macs never share an identity.
public struct FileIdentityStore: Sendable {
    struct Stored: Codable {
        var key: String
        var hardware: String?
        var createdAt: Date
    }

    public struct Loaded: Sendable {
        public let identity: DeviceIdentity
        /// The stored key was another Mac's and has been replaced: anything that came with it (its account) is gone.
        public let replacedCopiedIdentity: Bool
        public let created: Bool
    }

    private let path: String
    private let hardwareID: @Sendable () -> String?

    public init(url: URL, hardwareID: @escaping @Sendable () -> String? = HardwareBinding.currentID) {
        path = url.path
        self.hardwareID = hardwareID
    }

    private var url: URL { URL(fileURLWithPath: path) }

    public var exists: Bool { FileManager.default.fileExists(atPath: path) }

    /// The stored identity if it was made on this Mac, else a new one saved for next time. `beforeReplacing` runs before
    /// a copied key is replaced (it drops the copied account); if it throws, nothing changes.
    public func loadOrCreate(name: String, beforeReplacing: () throws -> Void = {}) throws -> Loaded {
        let current = hardwareID()
        if let stored = try load(), let data = Data(base64Encoded: stored.key),
           let identity = try? DeviceIdentity(name: name, privateKeyData: data) {
            switch HardwareBinding.decide(stored: stored.hardware, current: current) {
            case .keep:
                return Loaded(identity: identity, replacedCopiedIdentity: false, created: false)
            case .bind(let hardware):
                try save(Stored(key: stored.key, hardware: hardware, createdAt: stored.createdAt))
                return Loaded(identity: identity, replacedCopiedIdentity: false, created: false)
            case .replace(let hardware):
                try beforeReplacing()
                let fresh = DeviceIdentity(name: name)
                try save(Stored(key: fresh.privateKeyData.base64EncodedString(), hardware: hardware, createdAt: Date()))
                return Loaded(identity: fresh, replacedCopiedIdentity: true, created: true)
            }
        }
        let identity = DeviceIdentity(name: name)
        try save(Stored(key: identity.privateKeyData.base64EncodedString(), hardware: current, createdAt: Date()))
        return Loaded(identity: identity, replacedCopiedIdentity: false, created: true)
    }

    /// The identity without creating one: nil before the first run.
    public func existing(name: String) -> DeviceIdentity? {
        guard let stored = try? load(), let data = Data(base64Encoded: stored.key) else { return nil }
        return try? DeviceIdentity(name: name, privateKeyData: data)
    }

    /// Removes the key: the next start makes a new identity (`macpeek-agent reset`).
    public func delete() throws {
        if exists { try FileManager.default.removeItem(at: url) }
    }

    private func load() throws -> Stored? {
        guard exists else { return nil }
        return try JSONDecoder().decode(Stored.self, from: Data(contentsOf: url))
    }

    private func save(_ stored: Stored) throws {
        try writeOwnerOnly(try JSONEncoder().encode(stored), to: url)
    }
}
