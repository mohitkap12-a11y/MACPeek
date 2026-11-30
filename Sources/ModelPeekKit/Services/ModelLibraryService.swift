import Foundation
import MacPeekCore

public protocol ModelLibraryReading: Sendable {
    /// The downloaded models of Ollama and LM Studio. Never throws: a runner that does not answer gets a note.
    func library() async -> ModelLibrarySnapshot
}

public protocol ModelControlling: Sendable {
    /// Re-reads the runner, checks the model is still the one the person saw and the action applies, then acts.
    func perform(_ action: ModelAction, on model: StoredModel) async -> ModelActionResult
}

/// Moves a file or folder to the Trash, so a deletion can be undone from Finder.
public protocol FileTrashing: Sendable {
    func exists(_ url: URL) -> Bool
    func trash(_ url: URL) throws
}

public struct SystemFileTrash: FileTrashing {
    public init() {}

    public func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    public func trash(_ url: URL) throws {
        #if os(macOS)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        #else
        throw ModelError.commandFailed("Moving to the Trash needs macOS.")
        #endif
    }
}

/// Lists and manages the models Ollama and LM Studio keep on disk, only through their own interfaces on this Mac:
///
/// - Ollama, through its API on `127.0.0.1:11434`: `GET /api/tags` and `/api/ps` to list; unload with
///   `POST /api/generate {"model", "keep_alive": 0}` (`/api/embed` for embedding models), which is how Ollama documents
///   unloading; delete with `DELETE /api/delete {"model"}`.
/// - LM Studio, through its local server on `127.0.0.1:1234`: `GET /api/v0/models` to list; unload with
///   `POST /api/v1/models/unload {"instance_id"}`, or `lms unload <key>` when the server is too old for it. LM Studio has
///   no delete API, so the model's file (or folder, for MLX models) as `lms ls --json` names it is moved to the Trash,
///   only when it lies inside LM Studio's models folder.
///
/// Every action re-reads the runner first and refuses when the model is gone, has changed (another digest), or the
/// action does not apply. A loaded model is never deleted: it has to be unloaded first.
public struct SystemModelLibrary: ModelLibraryReading, ModelControlling {
    public static let ollamaPort = SystemModelReader.ollamaPort
    public static let lmStudioPort = SystemModelReader.lmStudioPort
    static let listTimeout: TimeInterval = 2
    static let actionTimeout: TimeInterval = 60

    private let api: LocalAPISending
    private let runner: CommandRunning
    private let trash: FileTrashing
    /// A path, not a URL: URL is not Sendable on Linux.
    private let homePath: String
    private var home: URL { URL(fileURLWithPath: homePath, isDirectory: true) }
    private let fileExists: @Sendable (String) -> Bool
    private let readFile: @Sendable (URL) -> Data?
    private let resolve: @Sendable (URL) -> URL
    /// `lms ls --json` adds sizes to LM Studio's list. It starts a Node process, so polling readers leave it off.
    private let lmStudioSizes: Bool

    public init(api: LocalAPISending = LoopbackAPIClient(), runner: CommandRunning = ShellCommand(timeout: 20),
                trash: FileTrashing = SystemFileTrash(),
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                readFile: @escaping @Sendable (URL) -> Data? = { try? Data(contentsOf: $0) },
                resolve: @escaping @Sendable (URL) -> URL = { $0.resolvingSymlinksInPath() },
                lmStudioSizes: Bool = true) {
        self.api = api
        self.runner = runner
        self.trash = trash
        self.homePath = home.path
        self.fileExists = fileExists
        self.readFile = readFile
        self.resolve = resolve
        self.lmStudioSizes = lmStudioSizes
    }

    // MARK: Reading

    public func library() async -> ModelLibrarySnapshot {
        var libraries: [RunnerLibrary] = []
        switch await ollamaModels() {
        case .success(let (models, loadedKnown)):
            libraries.append(RunnerLibrary(runner: .ollama, models: models,
                                           note: loadedKnown ? nil : "Ollama did not say which models are loaded, so none can be unloaded or deleted right now."))
        case .failure:
            if ollamaInstalled {
                libraries.append(RunnerLibrary(runner: .ollama, models: [],
                                               note: "Ollama isn't running, so its models can't be listed. Start Ollama to manage them."))
            }
        }
        switch await lmStudioModels(withSizes: lmStudioSizes) {
        case .success(let models): libraries.append(RunnerLibrary(runner: .lmStudio, models: models, note: nil))
        case .failure:
            if lmStudioInstalled {
                libraries.append(RunnerLibrary(runner: .lmStudio, models: [],
                                               note: "LM Studio's local server is off. Turn it on in LM Studio's Developer tab to list and manage its models."))
            }
        }
        return ModelLibrarySnapshot(libraries: libraries)
    }

    private var ollamaInstalled: Bool {
        ["/Applications/Ollama.app", "/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", home.appendingPathComponent(".ollama").path]
            .contains(where: fileExists)
    }

    private var lmStudioInstalled: Bool {
        ["/Applications/LM Studio.app", home.appendingPathComponent(".lmstudio").path, home.appendingPathComponent(".cache/lm-studio").path]
            .contains(where: fileExists)
    }

    private struct Unanswered: Error {}

    /// Ollama's models, and whether `/api/ps` answered so `isLoaded` can be trusted. When it did not, every model looks
    /// unloaded, so actions refuse rather than delete a model that may be loaded.
    private func ollamaModels() async -> Result<([StoredModel], loadedKnown: Bool), Error> {
        do {
            let (status, tags) = try await api.send("GET", port: Self.ollamaPort, path: "/api/tags", body: nil, timeout: Self.listTimeout)
            guard (200..<300).contains(status) else { return .failure(LocalAPIError.badStatus(status)) }
            var loaded: Set<String>?
            if let (psStatus, ps) = try? await api.send("GET", port: Self.ollamaPort, path: "/api/ps", body: nil, timeout: Self.listTimeout),
               (200..<300).contains(psStatus), let running = OllamaPSParser.parse(ps) {
                loaded = Set(running.map(\.name))
            }
            guard let models = OllamaTagsParser.parse(tags, loaded: loaded ?? []) else { return .failure(Unanswered()) }
            return .success((models.sorted { $0.name < $1.name }, loadedKnown: loaded != nil))
        } catch {
            return .failure(error)
        }
    }

    private func lmStudioModels(withSizes: Bool) async -> Result<[StoredModel], Error> {
        do {
            let (status, data) = try await api.send("GET", port: Self.lmStudioPort, path: "/api/v0/models", body: nil, timeout: Self.listTimeout)
            guard (200..<300).contains(status) else { return .failure(LocalAPIError.badStatus(status)) }
            var sizes: [String: UInt64] = [:]
            if withSizes, let entries = await lmsList() {
                for entry in entries { if let size = entry.sizeBytes { sizes[entry.key] = size } }
            }
            guard let models = LMStudioLibraryParser.parse(data, sizes: sizes) else { return .failure(Unanswered()) }
            return .success(models.sorted { $0.name < $1.name })
        } catch {
            return .failure(error)
        }
    }

    private var lmsPath: String? { LMStudioPaths.cliCandidates(home: home).first(where: fileExists) }

    private func lmsList() async -> [LMSListParser.Entry]? {
        guard let lms = lmsPath, let output = try? await runner.run(lms, ["ls", "--json"]), output.status == 0 else { return nil }
        return LMSListParser.parse(output.stdout)
    }

    // MARK: Actions

    public func perform(_ action: ModelAction, on model: StoredModel) async -> ModelActionResult {
        if let problem = ModelManagement.problem(with: model) { return .failed(problem) }
        let current: StoredModel
        switch await find(model) {
        case .success(let found): current = found
        case .failure(let refusal): return refusal.result
        }
        switch action {
        case .unload:
            guard current.isLoaded else { return .changed("\(model.name) is not loaded.") }
            return current.runner == .ollama ? await ollamaUnload(current) : await lmStudioUnload(current)
        case .delete:
            guard !current.isLoaded else { return .changed("\(model.name) is loaded. Unload it first, then delete it.") }
            return current.runner == .ollama ? await ollamaDelete(current) : await lmStudioDelete(current)
        }
    }

    private struct Refusal: Error { let result: ModelActionResult }

    private func find(_ model: StoredModel) async -> Result<StoredModel, Refusal> {
        let listed: Result<[StoredModel], Error>
        if model.runner == .ollama {
            switch await ollamaModels() {
            case .success(let (models, loadedKnown)):
                guard loadedKnown else {
                    return .failure(Refusal(result: .failed("Ollama did not say which models are loaded, so MacPeek did nothing. Try again.")))
                }
                listed = .success(models)
            case .failure(let error): listed = .failure(error)
            }
        } else {
            listed = await lmStudioModels(withSizes: false)
        }
        switch listed {
        case .failure:
            return .failure(Refusal(result: .failed(model.runner == .ollama ? "Ollama isn't running." : "LM Studio's local server is off.")))
        case .success(let models):
            guard let found = models.first(where: { $0.isSameModel(as: model) }) else {
                return .failure(Refusal(result: .changed("\(model.name) no longer exists, or is now a different model.")))
            }
            return .success(found)
        }
    }

    private func json(_ object: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: object) }

    /// The runner's own error text (`{"error": "…"}`, or `{"error": {"message": "…"}}`), else the HTTP status.
    static func errorMessage(_ data: Data, status: Int) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let text = LooseJSON.text(object, "error") { return text }
            if let nested = LooseJSON.object(object, "error"), let text = LooseJSON.text(nested, "message") { return text }
        }
        return "answered with HTTP \(status)"
    }

    private func ollamaUnload(_ model: StoredModel) async -> ModelActionResult {
        do {
            let body = json(["model": model.name, "keep_alive": 0])
            let (status, data) = try await api.send("POST", port: Self.ollamaPort, path: "/api/generate", body: body, timeout: Self.actionTimeout)
            if (200..<300).contains(status) { return .done }
            // Embedding models do not generate; /api/embed unloads them the same way.
            let embed = json(["model": model.name, "input": [String](), "keep_alive": 0])
            let (embedStatus, _) = try await api.send("POST", port: Self.ollamaPort, path: "/api/embed", body: embed, timeout: Self.actionTimeout)
            if (200..<300).contains(embedStatus) { return .done }
            return .failed(Self.errorMessage(data, status: status))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func ollamaDelete(_ model: StoredModel) async -> ModelActionResult {
        do {
            let (status, data) = try await api.send("DELETE", port: Self.ollamaPort, path: "/api/delete",
                                                    body: json(["model": model.name]), timeout: Self.actionTimeout)
            return (200..<300).contains(status) ? .done : .failed(Self.errorMessage(data, status: status))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func lmStudioUnload(_ model: StoredModel) async -> ModelActionResult {
        do {
            let (status, data) = try await api.send("POST", port: Self.lmStudioPort, path: "/api/v1/models/unload",
                                                    body: json(["instance_id": model.name]), timeout: Self.actionTimeout)
            if (200..<300).contains(status) { return .done }
            // LM Studio before 0.4 has no /api/v1; its command-line tool unloads on every version.
            guard status == 404 || status == 405, let lms = lmsPath else { return .failed(Self.errorMessage(data, status: status)) }
            let output = try await runner.run(lms, ["unload", model.name])
            guard output.status == 0 else {
                let detail = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return .failed(detail.isEmpty ? "lms exited with status \(output.status)" : String(detail.prefix(300)))
            }
            return .done
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func lmStudioDelete(_ model: StoredModel) async -> ModelActionResult {
        guard lmsPath != nil else {
            return .failed("LM Studio's command-line tool (lms) was not found, so MacPeek can't tell where the model's files are. Delete it in LM Studio's My Models tab.")
        }
        guard let entries = await lmsList() else { return .failed("lms could not list LM Studio's models.") }
        guard let path = entries.first(where: { $0.key == model.name })?.path else {
            return .changed("lms does not list \(model.name), so MacPeek can't tell where its files are.")
        }
        let settings = readFile(home.appendingPathComponent(".lmstudio/settings.json"))
        switch LMStudioPaths.target(for: path, roots: LMStudioPaths.modelRoots(home: home, settingsData: settings), resolve: resolve) {
        case .failure(let error): return .failed(error.localizedDescription)
        case .success(let url):
            guard trash.exists(url) else { return .changed("\(model.name)'s files are already gone.") }
            do {
                try trash.trash(url)
                return .done
            } catch {
                return .failed(error.localizedDescription)
            }
        }
    }
}
