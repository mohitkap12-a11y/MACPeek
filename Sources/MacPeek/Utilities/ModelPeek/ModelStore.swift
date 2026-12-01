#if os(macOS)
import Foundation
import ModelPeekKit

/// Observable state for ModelPeek. Reads runners every few seconds while the screen is open; CPU and GPU need two
/// readings, so they appear from the second one. The downloaded models (Ollama, LM Studio) are read when the screen
/// opens, every 30 seconds while it is open, and after each action. Unload and delete run only after an inline
/// confirmation. Nothing runs in the background.
@MainActor
final class ModelStore: ObservableObject {
    @Published private(set) var snapshot: ModelSnapshot?
    @Published private(set) var error: String?
    @Published private(set) var library: ModelLibrarySnapshot?
    @Published private(set) var busyModelID: String?
    @Published private(set) var banner: Banner?

    private let reader: ModelReading
    private let libraryReader: ModelLibraryReading
    private let controller: ModelControlling
    private let settings: AppSettings
    private var task: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    private var previous: ModelSamplingState?
    private var lastLibraryRead: Date?

    init(reader: ModelReading, library: ModelLibraryReading & ModelControlling, settings: AppSettings) {
        self.reader = reader
        self.libraryReader = library
        self.controller = library
        self.settings = settings
    }

    func refreshLibrary() async {
        let result = await libraryReader.library()
        guard !Task.isCancelled else { return }
        library = result
        lastLibraryRead = Date()
    }

    /// The downloaded model behind a loaded one, so a loaded model can be unloaded from the runner's card.
    func stored(_ model: LoadedModel, of runner: RunnerKind) -> StoredModel? {
        library?.libraries.first { $0.runner == runner }?.models.first {
            $0.name == model.name || (runner == .ollama && $0.name == OllamaModelNames.normalized(model.name))
        }
    }

    func perform(_ action: ModelAction, on model: StoredModel) {
        guard actionTask == nil else { return }
        busyModelID = model.id
        actionTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.controller.perform(action, on: model)
            self.busyModelID = nil
            self.actionTask = nil
            Log.modelPeek.info("\(action.rawValue, privacy: .public) \(model.runner.rawValue, privacy: .public): \(String(describing: result), privacy: .public)")
            self.show(Banner(kind: result.isSuccess ? .success : .error, text: result.message(action: action, model: model)))
            await self.refreshLibrary()
            await self.refreshOnce()
        }
    }

    private func show(_ banner: Banner) {
        self.banner = banner
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { self?.banner = nil }
        }
    }

    func refreshOnce() async {
        do {
            let (result, state) = try await reader.snapshot(previous: previous)
            guard !Task.isCancelled else { return }
            snapshot = result
            previous = state
            error = nil
        } catch {
            if Task.isCancelled { return }
            self.error = error.localizedDescription
            Log.modelPeek.error("read failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func startPolling() {
        stopPolling()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshOnce()
                if self.lastLibraryRead.map({ Date().timeIntervalSince($0) >= 30 }) ?? true { await self.refreshLibrary() }
                let seconds = max(self.settings.refreshInterval, 3)
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        }
    }

    func stopPolling() {
        task?.cancel()
        task = nil
        previous = nil
        lastLibraryRead = nil
    }
}
#endif
