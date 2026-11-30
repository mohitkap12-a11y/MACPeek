#if os(macOS)
import SwiftUI
import MacPeekCore
import ModelPeekKit

/// ModelPeek's screen: one card per local LLM runner, with its loaded models and what its processes use, then the models
/// Ollama and LM Studio have on disk, each of which can be unloaded or deleted after a confirmation.
struct ModelPeekView: View {
    @EnvironmentObject private var store: ModelStore

    var body: some View {
        VStack(spacing: 0) {
            if let banner = store.banner {
                BannerView(banner: banner)
            } else if let error = store.error, store.snapshot != nil {
                BannerView(banner: Banner(kind: .error, text: "Couldn't refresh: \(error) Showing the last reading."))
            }
            content
            Divider()
            HStack {
                Text("Local only · asks runners' APIs on 127.0.0.1")
                Spacer()
                Button { Task { await store.refreshOnce(); await store.refreshLibrary() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Refresh now")
                    .keyboardShortcut("r", modifiers: .command)
                    .accessibilityLabel("Refresh local models")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder private var content: some View {
        if let error = store.error, store.snapshot == nil {
            ErrorState(message: error, retryTitle: "Try again") { Task { await store.refreshOnce() } }
        } else if let snapshot = store.snapshot {
            let libraries = store.library?.libraries ?? []
            if snapshot.runners.isEmpty && libraries.isEmpty {
                EmptyState(symbol: "brain", title: "No local LLM runner is running",
                           message: "ModelPeek recognises Ollama, LM Studio, MLX (mlx_lm), llama.cpp and llamafile.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(snapshot.runners) { runner in RunnerCard(runner: runner) }
                        if !libraries.isEmpty {
                            SectionLabel(text: "Downloaded models", trailing: store.library.map { "\($0.modelCount)" })
                                .padding(.top, 4)
                            ForEach(libraries) { library in LibraryCard(library: library) }
                        }
                    }
                    .padding(12)
                }
                .frame(maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking for local LLM runners…").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct RunnerCard: View {
    @EnvironmentObject private var store: ModelStore
    let runner: LLMRunner
    @State private var showProcesses = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                IconTile(symbol: "brain")
                VStack(alignment: .leading, spacing: 1) {
                    Text(runner.kind.displayName).font(.system(size: 13, weight: .semibold))
                    Text(usage).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadge(text: runner.models.isEmpty ? "No model loaded" : (runner.models.count == 1 ? "1 model" : "\(runner.models.count) models"),
                            tone: runner.models.isEmpty ? .neutral : .info)
            }
            ForEach(runner.models) { model in ModelRow(model: model, stored: store.stored(model, of: runner.kind)) }
            if let note = runner.note { Text(note).font(.caption).foregroundStyle(.secondary) }
            DisclosureGroup("Processes (\(runner.processes.count))", isExpanded: $showProcesses) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(runner.processes) { process in
                        HStack {
                            Text("\(process.name) · \(process.role)").font(.caption).lineLimit(1)
                            Text("PID \(process.pid)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(process.memoryFootprintBytes.map(ByteCountText.memory) ?? "—").font(.caption.monospacedDigit())
                        }
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption)
        }
        .peekCard()
    }

    private var usage: String {
        var parts: [String] = []
        if let memory = runner.memoryFootprintBytes { parts.append(ByteCountText.memory(memory) + " memory") }
        if let cpu = runner.cpuPercent { parts.append(String(format: "%.0f%% CPU", cpu)) }
        if let gpu = runner.gpuPercent { parts.append(String(format: "%.0f%% GPU", gpu)) }
        return parts.isEmpty ? "Measuring…" : parts.joined(separator: " · ")
    }
}

private struct ModelRow: View {
    @EnvironmentObject private var store: ModelStore
    let model: LoadedModel
    /// The same model in the runner's library, when it has one: then it can be unloaded here.
    let stored: StoredModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(model.name).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1).textSelection(.enabled)
                Spacer()
                if let split = model.processorSplit { StatusBadge(text: split, tone: .info) }
                if let stored, stored.isLoaded {
                    if store.busyModelID == stored.id { ProgressView().controlSize(.small) }
                    Button("Unload") { store.perform(.unload, on: stored) }
                        .controlSize(.small)
                        .disabled(store.busyModelID != nil)
                        .help("Free its memory. The model stays on disk.")
                }
            }
            let details = detailText
            if !details.isEmpty { Text(details).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(8)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
    }

    private var detailText: String {
        var parts: [String] = []
        if let size = model.sizeBytes { parts.append(ByteCountText.memory(size)) }
        if let gpu = model.gpuBytes, model.sizeBytes != nil { parts.append(ByteCountText.memory(gpu) + " on GPU") }
        if let parameters = model.parameterSize { parts.append(parameters) }
        if let quantization = model.quantization { parts.append(quantization) }
        if let context = model.contextLength { parts.append("\(context) context") }
        if model.source == .commandLine { parts.append("from its command line") }
        return parts.joined(separator: " · ")
    }
}
/// One runner's downloaded models. Unloading frees memory at once; deleting asks first, and a loaded model must be
/// unloaded before it can be deleted.
private struct LibraryCard: View {
    @EnvironmentObject private var store: ModelStore
    let library: RunnerLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                IconTile(symbol: "externaldrive")
                VStack(alignment: .leading, spacing: 1) {
                    Text(library.runner.displayName).font(.system(size: 13, weight: .semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let note = library.note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            } else if library.models.isEmpty {
                Text("No models downloaded.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(library.models) { model in StoredModelRow(model: model) }
        }
        .peekCard()
    }

    private var subtitle: String {
        var parts = [library.models.count == 1 ? "1 model" : "\(library.models.count) models"]
        if let total = library.totalBytes { parts.append(ByteCountText.memory(total) + " on disk") }
        return parts.joined(separator: " · ")
    }
}

private struct StoredModelRow: View {
    @EnvironmentObject private var store: ModelStore
    let model: StoredModel
    @State private var confirmingDelete = false

    private var busy: Bool { store.busyModelID == model.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.name).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1).textSelection(.enabled)
                    let details = detailText
                    if !details.isEmpty { Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if model.isLoaded { StatusBadge(text: "Loaded", tone: .info) }
                if busy { ProgressView().controlSize(.small) }
                if !confirmingDelete {
                    if model.isLoaded {
                        Button("Unload") { store.perform(.unload, on: model) }
                            .disabled(store.busyModelID != nil)
                            .help("Free its memory. The model stays on disk.")
                    }
                    Button("Delete…", role: .destructive) { confirmingDelete = true }
                        .disabled(store.busyModelID != nil || model.isLoaded)
                        .help(model.isLoaded ? "Unload it first." : deleteHelp)
                }
            }
            .controlSize(.small)
            if confirmingDelete {
                KillConfirmationView(title: confirmTitle, confirmLabel: model.runner == .lmStudio ? "Move to Trash" : "Delete",
                                     destructive: true,
                                     onCancel: { confirmingDelete = false },
                                     onConfirm: { confirmingDelete = false; store.perform(.delete, on: model) })
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
    }

    private var deleteHelp: String {
        model.runner == .lmStudio ? "Move its files to the Trash." : "Delete it from Ollama. It can be pulled again."
    }

    private var confirmTitle: String {
        let size = model.sizeBytes.map { " (\(ByteCountText.memory($0)))" } ?? ""
        return model.runner == .lmStudio
            ? "Move \(model.name)\(size) to the Trash?"
            : "Delete \(model.name)\(size)? Ollama removes it for good; pull it again to get it back."
    }

    private var detailText: String {
        var parts: [String] = []
        if let size = model.sizeBytes { parts.append(ByteCountText.memory(size)) }
        if let parameters = model.parameterSize { parts.append(parameters) }
        if let quantization = model.quantization { parts.append(quantization) }
        if let type = model.type, type != "llm" { parts.append(type) }
        return parts.joined(separator: " · ")
    }
}
#endif
