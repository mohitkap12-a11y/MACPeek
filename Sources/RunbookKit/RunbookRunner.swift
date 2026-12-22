import Foundation

/// Runs runbooks on this Mac one at a time, in the order they arrive, and keeps the last few so consoles can follow them
/// (`runbook.status`). Starting the same run id twice returns the run already known, so a console can safely retry.
public actor RunbookRunner {
    /// Writes one line to the Mac's activity log.
    public typealias Log = @Sendable (_ event: String, _ outcome: String) async -> Void

    public static let keptRuns = 30
    /// More than this many waiting runs are refused, so one console can't pile up work on a Mac.
    public static let maxQueued = 20

    private let executor: ScriptExecuting
    private let clock: @Sendable () -> Date
    private var runs: [RunbookStatus] = []
    private var outputs: [String: RunbookOutput] = [:]
    private var requests: [String: (request: RunbookRequest, log: Log)] = [:]
    private var queue: [String] = []
    private var worker: Task<Void, Never>?
    private var cancelled: [String: String] = [:]
    private var observer: (@Sendable (RunbookStatus?) -> Void)?

    public init(executor: ScriptExecuting = SystemScriptExecutor(), clock: @escaping @Sendable () -> Date = { Date() }) {
        self.executor = executor
        self.clock = clock
    }

    /// Told the run in progress whenever one starts or ends (nil when nothing runs), for MacPeek's menu.
    public func setObserver(_ observer: (@Sendable (RunbookStatus?) -> Void)?) {
        self.observer = observer
        observer?(running)
    }

    /// Queues a checked request. The caller has validated it (`RunbookValidation`) and the console's permission.
    public func start(_ request: RunbookRequest, by actor: String, log: @escaping Log) -> Result<RunbookStatus, RunbookRefusal> {
        if let known = runs.first(where: { $0.id == request.id }) { return .success(known.withoutOutput) }
        guard queue.count < Self.maxQueued else { return .failure(RunbookRefusal("This Mac already has \(Self.maxQueued) runbooks waiting.")) }
        let status = RunbookStatus(request: request, startedBy: actor, createdAt: clock())
        runs.insert(status, at: 0)
        requests[request.id] = (request, log)
        outputs[request.id] = RunbookOutput()
        queue.append(request.id)
        trim()
        if worker == nil {
            worker = Task { await self.drain() }
        }
        return .success(status)
    }

    /// The run with this id, or every run kept, newest first. Full output only for one run, when asked.
    public func status(id: String? = nil, includeOutput: Bool = false) -> [RunbookStatus] {
        guard let id else { return runs.map(\.withoutOutput) }
        return runs.filter { $0.id == id }.map { includeOutput ? withOutput($0) : $0.withoutOutput }
    }

    /// The run in progress, if any.
    public var running: RunbookStatus? { runs.first { $0.phase == .running }?.withoutOutput }

    /// Stops a run: a waiting one never starts, a running one gets SIGTERM, then SIGKILL.
    public func cancel(id: String, reason: String) -> RunbookStatus? {
        guard let index = index(of: id) else { return nil }
        guard !runs[index].phase.isFinished else { return runs[index].withoutOutput }
        cancelled[id] = reason
        if runs[index].phase == .queued {
            queue.removeAll { $0 == id }
            runs[index].phase = .cancelled
            runs[index].detail = reason
            runs[index].finishedAt = clock()
            requests[id] = nil
        }
        return runs[index].withoutOutput
    }

    /// Stops everything waiting or running: "Allow runbooks" or Remote management was turned off.
    public func cancelAll(reason: String) {
        for run in runs where !run.phase.isFinished { _ = cancel(id: run.id, reason: reason) }
    }

    /// Waits until nothing is queued or running (for tests and for quitting cleanly).
    public func idle() async {
        while let worker { await worker.value }
    }

    // MARK: Running

    private func drain() async {
        while !queue.isEmpty {
            let id = queue.removeFirst()
            await run(id)
        }
        worker = nil
    }

    private func run(_ id: String) async {
        guard let (request, log) = requests[id], index(of: id) != nil else { return }
        update(id) {
            $0.phase = .running
            $0.startedAt = self.clock()
        }
        observer?(running)
        let end = await executor.run(request, output: { [weak self] data in
            await self?.append(id, data)
        }, isCancelled: { [weak self] in
            await self?.isCancelled(id) ?? true
        })
        update(id) { status in
            status.finishedAt = self.clock()
            switch end {
            case .exited(let code):
                status.phase = .finished
                status.exitCode = code
            case .timedOut:
                status.phase = .timedOut
                status.detail = "Stopped after its time limit of \(request.timeout) s."
            case .cancelled:
                status.phase = .cancelled
                status.detail = self.cancelled[id] ?? "Stopped."
            case .couldNotStart(let message):
                status.phase = .failed
                status.detail = message
            }
        }
        requests[id] = nil
        cancelled[id] = nil
        if let status = runs.first(where: { $0.id == id }) {
            await log(Self.event(for: status), status.summary)
        }
        observer?(running)
    }

    /// "Run runbook “Restart build agent” (4f1c…9a07)".
    public static func event(for status: RunbookStatus) -> String {
        "Run runbook “\(status.name)” (\(RunbookFingerprint.short(status.sha256)))"
    }

    private func isCancelled(_ id: String) -> Bool { cancelled[id] != nil }

    private func append(_ id: String, _ data: Data) {
        guard var output = outputs[id] else { return }
        output.append(data)
        outputs[id] = output
        update(id) { status in
            status.outputBytes = output.total
            status.outputTruncated = output.truncated
            status.outputTail = output.tailText
        }
    }

    private func withOutput(_ status: RunbookStatus) -> RunbookStatus {
        var copy = status
        copy.output = outputs[status.id]?.text ?? ""
        return copy
    }

    private func index(of id: String) -> Int? { runs.firstIndex { $0.id == id } }

    private func update(_ id: String, _ change: (inout RunbookStatus) -> Void) {
        guard let index = index(of: id) else { return }
        change(&runs[index])
    }

    /// Keeps the newest runs, never dropping one that is queued or running.
    private func trim() {
        while runs.count > Self.keptRuns, let last = runs.lastIndex(where: { $0.phase.isFinished }) {
            outputs[runs[last].id] = nil
            runs.remove(at: last)
        }
    }
}

public struct RunbookRefusal: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}
