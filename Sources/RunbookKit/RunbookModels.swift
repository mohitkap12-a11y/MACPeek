import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The shell a runbook runs in. Only the system's own shells, by absolute path, so a console never names an executable.
public enum RunbookShell: String, Codable, Sendable, CaseIterable {
    case zsh
    case bash

    public var path: String {
        switch self {
        case .zsh: return "/bin/zsh"
        case .bash: return "/bin/bash"
        }
    }
}

/// `runbook.start`: a saved script a console asks this Mac to run (MacPeek Remote Ultra, macpeek-remote docs/PRO.md §10).
/// The Mac checks `sha256` against `script` before running it, logs the name and fingerprint, and runs it as the user
/// MacPeek runs as, without a terminal and without administrator rights.
public struct RunbookRequest: Equatable, Codable, Sendable {
    /// Made by the console, one per run on this Mac. Starting the same id twice returns the run already known.
    public let id: String
    /// The runbook's id in the account's sync, so the console can group runs of one runbook.
    public let runbookID: String
    public let name: String
    public let shell: RunbookShell
    public let script: String
    /// Lowercase hex SHA-256 of `script`'s UTF-8 bytes, as the console showed it when the person confirmed the run.
    public let sha256: String
    /// Seconds before the script is stopped.
    public let timeout: Int

    public init(id: String, runbookID: String, name: String, shell: RunbookShell, script: String, sha256: String? = nil, timeout: Int) {
        self.id = id
        self.runbookID = runbookID
        self.name = name
        self.shell = shell
        self.script = script
        self.sha256 = sha256 ?? RunbookFingerprint.of(script)
        self.timeout = timeout
    }
}

public enum RunbookFingerprint {
    /// Lowercase hex SHA-256 of the script's UTF-8 bytes.
    public static func of(_ script: String) -> String {
        SHA256.hash(data: Data(script.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// "4f1c…9a07", as consoles and the activity log show it.
    public static func short(_ hex: String) -> String {
        guard hex.count > 8 else { return hex }
        return "\(hex.prefix(4))…\(hex.suffix(4))"
    }
}

/// What a console may send. Checked before anything runs.
public enum RunbookValidation {
    public static let maxScriptBytes = 64 * 1024
    public static let maxNameLength = 120
    public static let timeoutRange = 1...900
    public static let defaultTimeout = 60

    /// Why this request can't run, or nil.
    public static func problem(with request: RunbookRequest) -> String? {
        let name = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "The runbook has no name." }
        if name.count > maxNameLength { return "The runbook's name is longer than \(maxNameLength) characters." }
        if request.id.isEmpty || request.id.count > 64 { return "The run has no valid id." }
        if request.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "The script is empty." }
        if request.script.utf8.count > maxScriptBytes { return "The script is larger than 64 KB." }
        if request.script.contains("\u{0}") { return "The script contains a NUL character." }
        if !timeoutRange.contains(request.timeout) { return "The time limit must be between 1 second and 15 minutes." }
        if request.sha256.lowercased() != RunbookFingerprint.of(request.script) {
            return "The script does not match its fingerprint, so it was not run."
        }
        return nil
    }
}

/// One run of a runbook on this Mac.
public struct RunbookStatus: Equatable, Codable, Sendable, Identifiable {
    public enum Phase: String, Codable, Sendable {
        case queued, running
        /// Ended by itself; `exitCode` says how.
        case finished
        /// Stopped at its time limit.
        case timedOut
        /// Stopped from a console, from the Mac, or because runbooks were turned off.
        case cancelled
        /// Could not be started (for example, the shell is missing).
        case failed

        public var isFinished: Bool { self != .queued && self != .running }
    }

    public let id: String
    public let runbookID: String
    public let name: String
    public let shell: RunbookShell
    public let sha256: String
    public let timeout: Int
    /// The console device that asked for it.
    public let startedBy: String
    public var phase: Phase
    public let createdAt: Date
    public var startedAt: Date?
    public var finishedAt: Date?
    public var exitCode: Int32?
    /// Why it failed, was cancelled or timed out, in a sentence.
    public var detail: String?
    /// Standard output and standard error together, as written. Only in `runbook.status` answers that ask for it;
    /// otherwise the last few lines are in `outputTail`.
    public var output: String?
    public var outputTail: String
    /// Every byte the script wrote, kept or not.
    public var outputBytes: Int
    /// Whether output beyond `RunbookOutput.limit` was dropped (the start and the end are kept).
    public var outputTruncated: Bool

    public init(request: RunbookRequest, startedBy: String, createdAt: Date) {
        id = request.id
        runbookID = request.runbookID
        name = request.name
        shell = request.shell
        sha256 = request.sha256
        timeout = request.timeout
        self.startedBy = startedBy
        phase = .queued
        self.createdAt = createdAt
        outputTail = ""
        outputBytes = 0
        outputTruncated = false
    }

    public var duration: TimeInterval? {
        guard let startedAt else { return nil }
        return (finishedAt ?? Date()).timeIntervalSince(startedAt)
    }

    /// "Exit 0 in 2.1 s", "Timed out after 60 s", for the activity log.
    public var summary: String {
        let time = duration.map { String(format: "%.1f s", $0) } ?? "–"
        switch phase {
        case .queued: return "Queued"
        case .running: return "Running"
        case .finished: return "Exit \(exitCode ?? -1) in \(time)"
        case .timedOut: return "Timed out after \(timeout) s"
        case .cancelled: return "Stopped" + (detail.map { ": \($0)" } ?? "")
        case .failed: return "Failed: \(detail ?? "could not start")"
        }
    }

    /// Without the full output: what `runbook.status` sends unless a console asks for one run's output.
    public var withoutOutput: RunbookStatus {
        var copy = self
        copy.output = nil
        return copy
    }
}

/// `runbook.status` and `runbook.cancel`: one run by id, or (status only) every run the Mac keeps.
public struct RunbookStatusRequest: Equatable, Codable, Sendable {
    public let id: String?
    /// Include the full output (only with an id). Leaving it out keeps each answer small, which matters through the relay.
    public let includeOutput: Bool

    public init(id: String? = nil, includeOutput: Bool = false) {
        self.id = id
        self.includeOutput = includeOutput
    }

    private enum CodingKeys: String, CodingKey { case id, includeOutput }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        includeOutput = try c.decodeIfPresent(Bool.self, forKey: .includeOutput) ?? false
    }
}

/// Keeps a script's output within `limit` bytes: the first `headLimit` bytes and the most recent rest, so both how it
/// started and how it ended survive a chatty script.
public struct RunbookOutput: Sendable {
    public static let limit = 1024 * 1024
    public static let headLimit = 64 * 1024
    public static let tailLines = 12
    public static let tailBytes = 2048

    private var head = Data()
    private var tail = Data()
    public private(set) var total = 0

    public init() {}

    public var truncated: Bool { total > head.count + tail.count }

    public mutating func append(_ data: Data) {
        total += data.count
        var rest = data
        if head.count < Self.headLimit {
            let take = min(Self.headLimit - head.count, rest.count)
            head.append(rest.prefix(take))
            rest = rest.dropFirst(take)
        }
        guard !rest.isEmpty else { return }
        tail.append(rest)
        let tailLimit = Self.limit - Self.headLimit
        if tail.count > tailLimit { tail = tail.suffix(tailLimit) }
    }

    public var text: String {
        guard truncated else { return String(decoding: head + tail, as: UTF8.self) }
        let dropped = total - head.count - tail.count
        return String(decoding: head, as: UTF8.self) + "\n… \(dropped) bytes left out …\n" + String(decoding: tail, as: UTF8.self)
    }

    /// The last few lines, for status answers while it runs.
    public var tailText: String {
        let source = tail.isEmpty ? head : tail
        let text = String(decoding: source.suffix(Self.tailBytes), as: UTF8.self)
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(Self.tailLines).joined(separator: "\n")
    }
}
