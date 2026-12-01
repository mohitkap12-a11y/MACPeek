import XCTest
@testable import ModelPeekKit
import MacPeekCore

final class ModelLibraryTests: XCTestCase {
    /// Answers by "METHOD port path" and records every request with its body.
    final class FakeAPI: LocalAPISending, @unchecked Sendable {
        private let lock = NSLock()
        var answers: [String: (Int, String)]
        private var _requests: [(String, [String: Any])] = []
        init(_ answers: [String: (Int, String)]) { self.answers = answers }
        var requests: [(String, [String: Any])] { lock.lock(); defer { lock.unlock() }; return _requests }
        var keys: [String] { requests.map(\.0) }
        func send(_ method: String, port: Int, path: String, body: Data?, timeout: TimeInterval) async throws -> (status: Int, data: Data) {
            let key = "\(method) \(port) \(path)"
            let object = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            lock.lock(); _requests.append((key, object)); let answer = answers[key]; lock.unlock()
            guard let answer else { throw URLError(.cannotConnectToHost) }
            return (answer.0, Data(answer.1.utf8))
        }
    }

    final class FakeTrash: FileTrashing, @unchecked Sendable {
        private let lock = NSLock()
        var present: Set<String>
        private(set) var trashed: [String] = []
        init(present: Set<String>) { self.present = present }
        func exists(_ url: URL) -> Bool { lock.lock(); defer { lock.unlock() }; return present.contains(url.path) }
        func trash(_ url: URL) throws { lock.lock(); trashed.append(url.path); present.remove(url.path); lock.unlock() }
    }

    static let tags = #"""
    {"models":[{"name":"llama3.2:latest","model":"llama3.2:latest","modified_at":"2025-05-01T10:00:00Z","size":2019393189,
    "digest":"a80c4f17acd5","details":{"family":"llama","parameter_size":"3.2B","quantization_level":"Q4_K_M"}},
    {"name":"nomic-embed-text:latest","size":274302450,"digest":"0a109f422b47","details":{"family":"nomic-bert"}}]}
    """#
    static let ps = #"{"models":[{"name":"llama3.2:latest","size":3972526080,"size_vram":3972526080}]}"#
    static let lmModels = #"""
    {"data":[{"id":"qwen2.5-7b-instruct","type":"llm","arch":"qwen2","quantization":"Q4_K_M","state":"loaded"},
    {"id":"gemma-3-4b","type":"vlm","state":"not-loaded"}]}
    """#
    static let lmsList = #"""
    [{"type":"llm","modelKey":"qwen2.5-7b-instruct","path":"lmstudio-community/Qwen2.5-7B-Instruct-GGUF/Qwen2.5-7B-Instruct-Q4_K_M.gguf","sizeBytes":4683073952},
     {"type":"llm","modelKey":"gemma-3-4b","path":"lmstudio-community/gemma-3-4b-it-GGUF/gemma-3-4b-it-Q4_K_M.gguf","sizeBytes":3155000000},
     {"type":"llm","modelKey":"evil","path":"../../Documents"}]
    """#

    let home = URL(fileURLWithPath: "/Users/me")
    let lms = "/Users/me/.lmstudio/bin/lms"

    func standardAPI() -> FakeAPI {
        FakeAPI(["GET 11434 /api/tags": (200, Self.tags), "GET 11434 /api/ps": (200, Self.ps),
                 "GET 1234 /api/v0/models": (200, Self.lmModels)])
    }

    func library(_ api: FakeAPI, runner: ScriptedRunner = ScriptedRunner(["ls": ok(lmsList)]), trash: FakeTrash = FakeTrash(present: []),
                 files: Set<String> = []) -> SystemModelLibrary {
        let existing = files.union([lms])
        return SystemModelLibrary(api: api, runner: runner, trash: trash, home: home, fileExists: { existing.contains($0) },
                                  readFile: { _ in nil }, resolve: { $0 })
    }

    func testTagsParser() throws {
        let models = try XCTUnwrap(OllamaTagsParser.parse(Data(Self.tags.utf8), loaded: ["llama3.2:latest"]))
        XCTAssertEqual(models.map(\.name), ["llama3.2:latest", "nomic-embed-text:latest"])
        XCTAssertEqual(models[0].digest, "a80c4f17acd5")
        XCTAssertEqual(models[0].sizeBytes, 2_019_393_189)
        XCTAssertEqual(models[0].parameterSize, "3.2B")
        XCTAssertTrue(models[0].isLoaded)
        XCTAssertFalse(models[1].isLoaded)
        XCTAssertEqual(OllamaTagsParser.parse(Data(#"{"models":[]}"#.utf8), loaded: []), [])
        XCTAssertNil(OllamaTagsParser.parse(Data("nope".utf8), loaded: []))
    }

    func testLibraryListsBothRunnersWithLMStudioSizes() async {
        let snapshot = await library(standardAPI()).library()
        XCTAssertEqual(snapshot.libraries.map(\.runner), [.ollama, .lmStudio])
        XCTAssertEqual(snapshot.modelCount, 4)
        let lm = snapshot.libraries[1].models
        XCTAssertEqual(lm.map(\.name), ["gemma-3-4b", "qwen2.5-7b-instruct"])
        XCTAssertEqual(lm[1].sizeBytes, 4_683_073_952)
        XCTAssertTrue(lm[1].isLoaded)
    }

    func testRunnerThatDoesNotAnswerIsNotedOnlyWhenInstalled() async {
        let api = FakeAPI([:])
        let none = await library(api).library()
        XCTAssertEqual(none.libraries, [], "not installed: not shown")
        let installed = await library(api, files: ["/Applications/Ollama.app"]).library()
        XCTAssertEqual(installed.libraries.map(\.runner), [.ollama])
        XCTAssertNotNil(installed.libraries[0].note)
    }

    func testOllamaUnloadSendsKeepAliveZero() async throws {
        let api = standardAPI()
        api.answers["POST 11434 /api/generate"] = (200, "{}")
        let model = StoredModel(runner: .ollama, name: "llama3.2:latest", digest: "a80c4f17acd5", isLoaded: true)
        let result = await library(api).perform(.unload, on: model)
        XCTAssertEqual(result, .done)
        let body = try XCTUnwrap(api.requests.last { $0.0 == "POST 11434 /api/generate" }?.1)
        XCTAssertEqual(body["model"] as? String, "llama3.2:latest")
        XCTAssertEqual(body["keep_alive"] as? Int, 0)
    }

    func testOllamaUnloadFallsBackToEmbedForEmbeddingModels() async {
        let api = standardAPI()
        api.answers["GET 11434 /api/ps"] = (200, #"{"models":[{"name":"nomic-embed-text:latest"}]}"#)
        api.answers["POST 11434 /api/generate"] = (400, #"{"error":"\"nomic-embed-text\" does not support generate"}"#)
        api.answers["POST 11434 /api/embed"] = (200, "{}")
        let model = StoredModel(runner: .ollama, name: "nomic-embed-text:latest", digest: "0a109f422b47", isLoaded: true)
        let result = await library(api).perform(.unload, on: model)
        XCTAssertEqual(result, .done)
        XCTAssertTrue(api.keys.contains("POST 11434 /api/embed"))
    }

    func testUnloadingAModelThatIsNotLoadedIsRefused() async {
        let api = standardAPI()
        let model = StoredModel(runner: .ollama, name: "nomic-embed-text:latest", digest: "0a109f422b47", isLoaded: true)
        guard case .changed = await library(api).perform(.unload, on: model) else { return XCTFail("expected a refusal") }
        XCTAssertFalse(api.keys.contains("POST 11434 /api/generate"))
    }

    func testOllamaDelete() async throws {
        let api = standardAPI()
        api.answers["DELETE 11434 /api/delete"] = (200, "")
        let model = StoredModel(runner: .ollama, name: "nomic-embed-text:latest", digest: "0a109f422b47", isLoaded: false)
        let result = await library(api).perform(.delete, on: model)
        XCTAssertEqual(result, .done)
        XCTAssertEqual(api.requests.last?.1["model"] as? String, "nomic-embed-text:latest")
    }

    func testDeleteRefusesLoadedChangedOrMissingModels() async {
        let api = standardAPI()
        api.answers["DELETE 11434 /api/delete"] = (200, "")
        let lib = library(api)
        let loaded = StoredModel(runner: .ollama, name: "llama3.2:latest", digest: "a80c4f17acd5", isLoaded: false)
        guard case .changed(let reason) = await lib.perform(.delete, on: loaded) else { return XCTFail("loaded model deleted") }
        XCTAssertTrue(reason.contains("Unload"))
        let repulled = StoredModel(runner: .ollama, name: "nomic-embed-text:latest", digest: "ffffffffffff", isLoaded: false)
        guard case .changed = await lib.perform(.delete, on: repulled) else { return XCTFail("changed model deleted") }
        let gone = StoredModel(runner: .ollama, name: "mistral:latest", isLoaded: false)
        guard case .changed = await lib.perform(.delete, on: gone) else { return XCTFail("missing model deleted") }
        XCTAssertFalse(api.keys.contains("DELETE 11434 /api/delete"))
    }

    func testOllamaActionsRefuseWhenLoadedStateIsUnknown() async {
        for answer in [(500, "oops"), (200, "not json")] {
            let api = standardAPI()
            api.answers["GET 11434 /api/ps"] = answer
            api.answers["DELETE 11434 /api/delete"] = (200, "")
            let model = StoredModel(runner: .ollama, name: "llama3.2:latest", digest: "a80c4f17acd5", isLoaded: false)
            guard case .failed = await library(api).perform(.delete, on: model) else { return XCTFail("deleted without knowing it is unloaded") }
            XCTAssertFalse(api.keys.contains("DELETE 11434 /api/delete"))
            let snapshot = await library(api).library()
            XCTAssertEqual(snapshot.libraries.first?.models.count, 2, "still listed")
            XCTAssertNotNil(snapshot.libraries.first?.note)
        }
        let api = standardAPI()
        api.answers.removeValue(forKey: "GET 11434 /api/ps")
        let model = StoredModel(runner: .ollama, name: "nomic-embed-text:latest", digest: "0a109f422b47", isLoaded: false)
        guard case .failed = await library(api).perform(.delete, on: model) else { return XCTFail("deleted when /api/ps did not answer") }
    }

    func testOllamaErrorIsShown() async {
        let api = standardAPI()
        api.answers["DELETE 11434 /api/delete"] = (404, #"{"error":"model 'x' not found"}"#)
        let model = StoredModel(runner: .ollama, name: "nomic-embed-text:latest", digest: "0a109f422b47", isLoaded: false)
        let result = await library(api).perform(.delete, on: model)
        XCTAssertEqual(result, .failed("model 'x' not found"))
    }

    func testLMStudioUnloadUsesRESTThenCLI() async {
        let api = standardAPI()
        api.answers["POST 1234 /api/v1/models/unload"] = (200, "{}")
        let model = StoredModel(runner: .lmStudio, name: "qwen2.5-7b-instruct", isLoaded: true)
        let runner = ScriptedRunner(["ls": ok(Self.lmsList), "unload": ok("")])
        do { let r = await library(api, runner: runner).perform(.unload, on: model); XCTAssertEqual(r, .done) }
        XCTAssertFalse(runner.calls.contains { $0.1.first == "unload" })

        api.answers["POST 1234 /api/v1/models/unload"] = (404, "Not found")
        do { let r = await library(api, runner: runner).perform(.unload, on: model); XCTAssertEqual(r, .done) }
        XCTAssertEqual(runner.calls.last?.0, lms)
        XCTAssertEqual(runner.calls.last?.1, ["unload", "qwen2.5-7b-instruct"])
    }

    func testLMStudioDeleteMovesTheModelFileToTheTrash() async {
        let file = "/Users/me/.lmstudio/models/lmstudio-community/gemma-3-4b-it-GGUF/gemma-3-4b-it-Q4_K_M.gguf"
        let trash = FakeTrash(present: [file])
        let model = StoredModel(runner: .lmStudio, name: "gemma-3-4b", isLoaded: false)
        do { let r = await library(standardAPI(), trash: trash).perform(.delete, on: model); XCTAssertEqual(r, .done) }
        XCTAssertEqual(trash.trashed, [file])
    }

    func testLMStudioDeleteRefusesLoadedModelsAndMissingCLI() async {
        let trash = FakeTrash(present: [])
        let loaded = StoredModel(runner: .lmStudio, name: "qwen2.5-7b-instruct", isLoaded: false)
        guard case .changed = await library(standardAPI(), trash: trash).perform(.delete, on: loaded) else { return XCTFail() }
        let noCLI = SystemModelLibrary(api: standardAPI(), runner: ScriptedRunner([:]), trash: trash, home: home,
                                       fileExists: { _ in false }, readFile: { _ in nil }, resolve: { $0 })
        guard case .failed = await noCLI.perform(.delete, on: StoredModel(runner: .lmStudio, name: "gemma-3-4b", isLoaded: false)) else {
            return XCTFail()
        }
        XCTAssertEqual(trash.trashed, [])
    }

    func testTrashTargetStaysInsideTheModelsFolder() {
        let roots = LMStudioPaths.modelRoots(home: home, settingsData: Data(#"{"downloadsFolder":"/Volumes/Big/models"}"#.utf8))
        XCTAssertEqual(roots.first?.path, "/Volumes/Big/models")
        let identity: (URL) -> URL = { $0 }
        XCTAssertEqual(try? LMStudioPaths.target(for: "pub/repo/file.gguf", roots: roots, resolve: identity).get().path, "/Volumes/Big/models/pub/repo/file.gguf")
        XCTAssertEqual(LMStudioPaths.target(for: "../../Documents", roots: roots, resolve: identity), .failure(.unsafePath))
        XCTAssertEqual(LMStudioPaths.target(for: "pub", roots: roots, resolve: identity), .failure(.outsideModelsFolder), "a publisher folder is too high")
        XCTAssertEqual(LMStudioPaths.target(for: "/Users/me/Documents/x/y", roots: roots, resolve: identity), .failure(.outsideModelsFolder))
        // A symlink inside the models folder that points elsewhere is refused.
        let escaping: (URL) -> URL = { $0.path.hasSuffix("pub/link") ? URL(fileURLWithPath: "/Users/me/Documents") : $0 }
        XCTAssertEqual(LMStudioPaths.target(for: "pub/link", roots: roots, resolve: escaping), .failure(.outsideModelsFolder))
    }

    func testNamesThatAreNotModelNamesAreRefused() {
        XCTAssertNotNil(ModelManagement.problem(with: StoredModel(runner: .ollama, name: "--all", isLoaded: false)))
        XCTAssertNotNil(ModelManagement.problem(with: StoredModel(runner: .ollama, name: "a\nb", isLoaded: false)))
        XCTAssertNotNil(ModelManagement.problem(with: StoredModel(runner: .mlx, name: "x", isLoaded: false)))
        XCTAssertNil(ModelManagement.problem(with: StoredModel(runner: .ollama, name: "hf.co/bartowski/Llama-3.2-3B-GGUF:Q4_K_M", isLoaded: false)))
    }

    func testLMSListParser() {
        let entries = LMSListParser.parse(Self.lmsList)
        XCTAssertEqual(entries?.count, 3)
        XCTAssertEqual(entries?.first?.sizeBytes, 4_683_073_952)
        XCTAssertNil(LMSListParser.parse("not json"))
    }
}
