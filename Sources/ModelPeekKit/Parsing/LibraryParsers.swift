import Foundation
import MacPeekCore

/// Ollama's `GET /api/tags`: every model it has on disk.
public enum OllamaTagsParser {
    public static func parse(_ data: Data, loaded: Set<String>) -> [StoredModel]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let models = root["models"] as? [Any] else { return root["models"] == nil ? nil : [] }
        return models.compactMap { $0 as? [String: Any] }.compactMap { object in
            guard let name = LooseJSON.text(object, "name") ?? LooseJSON.text(object, "model") else { return nil }
            let details = LooseJSON.object(object, "details") ?? [:]
            return StoredModel(runner: .ollama, name: name, sizeBytes: LooseJSON.uint64(object, "size"),
                               digest: LooseJSON.text(object, "digest"), parameterSize: LooseJSON.text(details, "parameter_size"),
                               quantization: LooseJSON.text(details, "quantization_level"), family: LooseJSON.text(details, "family"),
                               modifiedAt: LooseJSON.text(object, "modified_at"),
                               isLoaded: loaded.contains(name) || loaded.contains(OllamaModelNames.normalized(name)))
        }
    }
}

public enum OllamaModelNames {
    /// "llama3.2" → "llama3.2:latest"; a name with a tag is kept.
    public static func normalized(_ name: String) -> String {
        let last = name.split(separator: "/").last.map(String.init) ?? name
        return last.contains(":") ? name : name + ":latest"
    }
}

/// LM Studio's `GET /api/v0/models`: every downloaded model, loaded or not.
public enum LMStudioLibraryParser {
    public static func parse(_ data: Data, sizes: [String: UInt64] = [:]) -> [StoredModel]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = root["data"] as? [Any] else { return nil }
        return list.compactMap { $0 as? [String: Any] }.compactMap { object in
            guard let name = LooseJSON.text(object, "id") else { return nil }
            return StoredModel(runner: .lmStudio, name: name, sizeBytes: sizes[name], quantization: LooseJSON.text(object, "quantization"),
                               family: LooseJSON.text(object, "arch"), type: LooseJSON.text(object, "type"),
                               isLoaded: LooseJSON.text(object, "state")?.lowercased() == "loaded")
        }
    }
}

/// `lms ls --json`: the downloaded models with where their files are (relative to LM Studio's models folder) and size.
public enum LMSListParser {
    public struct Entry: Equatable, Sendable {
        public let key: String
        public let path: String?
        public let sizeBytes: UInt64?
    }

    public static func parse(_ text: String) -> [Entry]? {
        guard let list = LooseJSON.parse(text) as? [Any] else { return nil }
        return list.compactMap { $0 as? [String: Any] }.compactMap { object in
            guard let key = LooseJSON.text(object, "modelKey") ?? LooseJSON.text(object, "key") ?? LooseJSON.text(object, "id") else { return nil }
            return Entry(key: key, path: LooseJSON.text(object, "path"), sizeBytes: LooseJSON.uint64(object, "sizeBytes"))
        }
    }
}

/// The folder LM Studio downloads to: `downloadsFolder` in `~/.lmstudio/settings.json` when set, else its defaults.
public enum LMStudioPaths {
    public static func modelRoots(home: URL, settingsData: Data?) -> [URL] {
        var roots: [URL] = []
        if let data = settingsData, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let folder = LooseJSON.text(object, "downloadsFolder"), folder.hasPrefix("/") {
            roots.append(URL(fileURLWithPath: folder, isDirectory: true))
        }
        roots.append(home.appendingPathComponent(".lmstudio/models", isDirectory: true))
        roots.append(home.appendingPathComponent(".cache/lm-studio/models", isDirectory: true))
        return roots
    }

    public static func cliCandidates(home: URL) -> [String] {
        [home.appendingPathComponent(".lmstudio/bin/lms").path, home.appendingPathComponent(".cache/lm-studio/bin/lms").path]
    }

    /// The file or folder to move to the Trash for a model whose `lms ls` path is `path`, or why there is none. It must
    /// lie inside one of the model roots, at least two levels down (publisher/model/…), after resolving symlinks, so a
    /// path can never point MacPeek at anything outside LM Studio's models folder or at the folder itself.
    public static func target(for path: String, roots: [URL], resolve: (URL) -> URL = { $0.resolvingSymlinksInPath() }) -> Result<URL, ModelLibraryError> {
        guard !path.isEmpty, !path.contains(".."), !path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            return .failure(.unsafePath)
        }
        for root in roots {
            let resolvedRoot = resolve(root).standardizedFileURL
            let candidate = path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
            let resolved = resolve(candidate).standardizedFileURL
            let rootComponents = resolvedRoot.pathComponents
            let components = resolved.pathComponents
            guard components.count >= rootComponents.count + 2, Array(components.prefix(rootComponents.count)) == rootComponents else { continue }
            return .success(resolved)
        }
        return .failure(.outsideModelsFolder)
    }
}

public enum ModelLibraryError: Error, Equatable, LocalizedError {
    case unsafePath
    case outsideModelsFolder

    public var errorDescription: String? {
        switch self {
        case .unsafePath: return "LM Studio reported a path MacPeek will not touch."
        case .outsideModelsFolder: return "The model's files are not inside LM Studio's models folder, so MacPeek leaves them alone."
        }
    }
}
