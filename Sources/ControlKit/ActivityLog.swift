import Foundation
import PeekKit

/// Every tool call agents made, newest first, kept for Settings → AI & MCP. Arguments are shortened; outputs are not kept.
public final class ActivityLog: @unchecked Sendable {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public enum Outcome: String, Codable, Sendable {
            case done, approved, declined, refused, failed
        }
        public var id: UUID
        public var date: Date
        public var client: String
        public var tool: String
        public var arguments: String
        public var outcome: Outcome
        public var message: String

        public init(id: UUID = UUID(), date: Date, client: String, tool: String, arguments: String, outcome: Outcome, message: String) {
            self.id = id; self.date = date; self.client = client; self.tool = tool; self.arguments = arguments
            self.outcome = outcome; self.message = message
        }
    }

    public let url: URL?
    public let capacity: Int
    private let lock = NSLock()
    private var storage: [Entry]
    private var observers: [@Sendable ([Entry]) -> Void] = []

    public init(url: URL? = nil, capacity: Int = 500) {
        self.url = url
        self.capacity = capacity
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        storage = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? decoder.decode([Entry].self, from: $0) } ?? []
    }

    public var entries: [Entry] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }

    public func observe(_ observer: @escaping @Sendable ([Entry]) -> Void) {
        lock.lock(); observers.append(observer); lock.unlock()
    }

    public func append(_ entry: Entry) {
        lock.lock()
        storage.insert(entry, at: 0)
        if storage.count > capacity { storage.removeLast(storage.count - capacity) }
        let snapshot = storage, observers = self.observers
        lock.unlock()
        persist(snapshot)
        for observer in observers { observer(snapshot) }
    }

    public func clear() {
        lock.lock(); storage.removeAll(); let observers = self.observers; lock.unlock()
        persist([])
        for observer in observers { observer([]) }
    }

    private func persist(_ entries: [Entry]) {
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(entries).write(to: url, options: .atomic)
    }

    static func shorten(_ arguments: JSONValue) -> String {
        let text = arguments.jsonText
        return text.count > 200 ? String(text.prefix(199)) + "…" : text
    }
}
