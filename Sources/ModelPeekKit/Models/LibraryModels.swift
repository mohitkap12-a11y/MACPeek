import Foundation

/// A model a runner has on disk (downloaded), whether or not it is loaded. Only Ollama and LM Studio keep a library
/// MacPeek can list and manage; MLX, llama.cpp and llamafile take a file path and have no library of their own.
public struct StoredModel: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: String { runner.rawValue + "/" + name }
    public let runner: RunnerKind
    /// Ollama: `name:tag` ("llama3.2:latest"). LM Studio: the model key ("qwen2.5-7b-instruct").
    public let name: String
    /// Size on disk, as the runner reports it.
    public let sizeBytes: UInt64?
    /// Ollama's content digest. The Mac compares it before deleting, so a model re-pulled under the same name since the
    /// console saw it is not deleted by mistake.
    public let digest: String?
    public let parameterSize: String?
    public let quantization: String?
    public let family: String?
    /// "llm", "embeddings", "vlm" (LM Studio's `type`).
    public let type: String?
    /// When it was last pulled or changed (Ollama's `modified_at`, as printed).
    public let modifiedAt: String?
    /// In memory right now.
    public let isLoaded: Bool

    public init(runner: RunnerKind, name: String, sizeBytes: UInt64? = nil, digest: String? = nil, parameterSize: String? = nil,
                quantization: String? = nil, family: String? = nil, type: String? = nil, modifiedAt: String? = nil,
                isLoaded: Bool) {
        self.runner = runner
        self.name = name
        self.sizeBytes = sizeBytes
        self.digest = digest
        self.parameterSize = parameterSize
        self.quantization = quantization
        self.family = family
        self.type = type
        self.modifiedAt = modifiedAt
        self.isLoaded = isLoaded
    }

    /// The same model as `other`, as far as the runner says: same runner and name, and the same digest when both have one.
    public func isSameModel(as other: StoredModel) -> Bool {
        guard runner == other.runner, name == other.name else { return false }
        if let digest, let otherDigest = other.digest { return digest == otherDigest }
        return true
    }
}

/// One runner's downloaded models, or why they could not be listed.
public struct RunnerLibrary: Identifiable, Equatable, Codable, Sendable {
    public var id: String { runner.rawValue }
    public let runner: RunnerKind
    public let models: [StoredModel]
    /// Set when the list could not be read (the runner is not running, its server is off).
    public let note: String?

    public init(runner: RunnerKind, models: [StoredModel], note: String?) {
        self.runner = runner
        self.models = models
        self.note = note
    }

    public var totalBytes: UInt64? {
        let sizes = models.compactMap(\.sizeBytes)
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }
}

public struct ModelLibrarySnapshot: Equatable, Codable, Sendable {
    public let libraries: [RunnerLibrary]

    public init(libraries: [RunnerLibrary]) {
        self.libraries = libraries
    }

    public var modelCount: Int { libraries.reduce(0) { $0 + $1.models.count } }
}

public enum ModelAction: String, Codable, Sendable, CaseIterable {
    /// Frees the memory; the model stays on disk.
    case unload
    /// Removes the model from disk. Ollama deletes it; LM Studio's files go to the Trash.
    case delete

    public var title: String {
        switch self {
        case .unload: return "Unload"
        case .delete: return "Delete"
        }
    }
}

public enum ModelActionResult: Equatable, Codable, Sendable {
    case done
    /// The model is gone, changed, or in a state where the action does not apply: nothing was done.
    case changed(String)
    case failed(String)

    public var isSuccess: Bool { self == .done }

    public func message(action: ModelAction, model: StoredModel) -> String {
        switch self {
        case .done:
            switch action {
            case .unload: return "Unloaded \(model.name)."
            case .delete:
                return model.runner == .lmStudio ? "Moved \(model.name) to the Trash." : "Deleted \(model.name)."
            }
        case .changed(let reason): return reason
        case .failed(let reason): return "Couldn't \(action.title.lowercased()) \(model.name): \(reason)"
        }
    }
}

/// Which runners MacPeek can manage, and what it can do there.
public enum ModelManagement {
    public static let runners: [RunnerKind] = [.ollama, .lmStudio]

    public static func supports(_ action: ModelAction, on runner: RunnerKind) -> Bool {
        runners.contains(runner)
    }

    /// Why a model name cannot be acted on, or nil. Names go into a JSON body or, for LM Studio, an argument list (never
    /// a shell), so this only refuses what no runner uses: control characters, a leading "-" (an option), "..", and
    /// absurd lengths.
    public static func problem(with model: StoredModel) -> String? {
        guard runners.contains(model.runner) else { return "\(model.runner.displayName) models cannot be managed." }
        let name = model.name
        guard !name.isEmpty, name.count <= 300 else { return "That is not a model name." }
        guard !name.hasPrefix("-"), !name.contains(".."), !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            return "That is not a model name."
        }
        if let digest = model.digest, digest.count > 200 { return "That is not a model digest." }
        return nil
    }
}
