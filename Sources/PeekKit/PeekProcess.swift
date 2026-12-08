import Foundation

/// Runs one peek's executable and talks to it (see `PeekProtocol`). Requests are answered in any order, matched by id.
/// The process gets a scrubbed environment, its own data folder as working directory and, on macOS, a sandbox that
/// blocks writing outside that folder and, unless the manifest lists hosts, the network.
public final class PeekProcess: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var executable: URL
        public var arguments: [String]
        public var dataFolder: URL
        public var peekID: String
        public var hostVersion: String
        /// The sandbox-exec profile to wrap the process in; nil runs it directly.
        public var sandboxProfile: String?

        public init(executable: URL, arguments: [String] = [], dataFolder: URL, peekID: String, hostVersion: String,
                    sandboxProfile: String? = nil) {
            self.executable = executable; self.arguments = arguments; self.dataFolder = dataFolder; self.peekID = peekID
            self.hostVersion = hostVersion; self.sandboxProfile = sandboxProfile
        }

        public init(peek: InstalledPeek, dataRoot: URL, hostVersion: String, sandbox: Bool = PeekSandbox.isAvailable) {
            let data = dataRoot.appendingPathComponent(peek.id, isDirectory: true)
            self.init(executable: peek.entryURL ?? peek.folder, arguments: peek.manifest.arguments ?? [], dataFolder: data,
                      peekID: peek.id, hostVersion: hostVersion,
                      sandboxProfile: sandbox ? PeekSandbox.profile(for: peek.manifest, dataFolder: data, peekFolder: peek.folder) : nil)
        }
    }

    public let configuration: Configuration
    private let lock = NSLock()
    private var process: Process?
    private var stdin: FileHandle?
    private var buffer = Data()
    private var errorBuffer = Data()
    private var pending: [Int: CheckedContinuation<RPCMessage, Error>] = [:]
    private var nextID = 1
    private var logLines: [String] = []
    private var exitHandlers: [@Sendable (Int32) -> Void] = []

    public init(configuration: Configuration) {
        self.configuration = configuration
    }

    deinit { terminate() }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return process?.isRunning ?? false
    }

    /// The last lines the peek wrote to stderr (and MacPeek's notes about it), newest last.
    public var log: [String] {
        lock.lock(); defer { lock.unlock() }
        return logLines
    }

    public func onExit(_ handler: @escaping @Sendable (Int32) -> Void) {
        lock.lock(); exitHandlers.append(handler); lock.unlock()
    }

    /// Starts the process and performs the `initialize` handshake.
    public func start(timeout: TimeInterval = 5) async throws {
        try launch()
        let result: PeekProtocol.InitializeResult = try await call(
            .initialize, PeekProtocol.InitializeParams(hostVersion: configuration.hostVersion), timeout: timeout)
        guard result.protocolVersion <= PeekProtocol.version else {
            terminate()
            throw RPCError(code: RPCError.invalidResult, message: "The peek speaks protocol \(result.protocolVersion); this MacPeek speaks \(PeekProtocol.version).")
        }
    }

    public func render(widget: String, size: WidgetSize, surface: PeekProtocol.Surface, timeout: TimeInterval = 5) async throws -> [PeekCard] {
        let result: PeekProtocol.RenderResult = try await call(.render, PeekProtocol.RenderParams(widget: widget, size: size, surface: surface),
                                                               timeout: timeout)
        return result.cards
    }

    public func tool(_ name: String, arguments: JSONValue, timeout: TimeInterval = 30) async throws -> PeekProtocol.ToolResult {
        try await call(.tool, PeekProtocol.ToolParams(name: name, arguments: arguments), timeout: timeout)
    }

    /// Asks the peek to exit, then terminates it if it does not.
    public func stop() async {
        guard isRunning else { return }
        _ = try? await send(method: PeekProtocol.Method.shutdown.rawValue, params: .object([:]), timeout: 1)
        terminate()
    }

    public func call<P: Encodable, R: Decodable>(_ method: PeekProtocol.Method, _ params: P, timeout: TimeInterval) async throws -> R {
        let message = try await send(method: method.rawValue, params: try JSONValue.encode(params), timeout: timeout)
        return try message.decodeResult(R.self)
    }

    /// The pipe to write to and the next request id, or nil when the peek is not running.
    private func reserveRequest() -> (FileHandle, Int)? {
        lock.lock(); defer { lock.unlock() }
        guard let stdin, process?.isRunning == true else { return nil }
        let id = nextID
        nextID += 1
        return (stdin, id)
    }

    /// Sends one request and waits for its answer.
    public func send(method: String, params: JSONValue, timeout: TimeInterval) async throws -> RPCMessage {
        guard let (stdin, id) = reserveRequest() else {
            throw RPCError(code: RPCError.unavailable, message: "\(configuration.peekID) is not running.")
        }
        let line = try RPCMessage(id: .number(Double(id)), method: method, params: params).line() + "\n"

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RPCMessage, Error>) in
            lock.lock()
            pending[id] = continuation
            lock.unlock()
            do {
                try stdin.write(contentsOf: Data(line.utf8))
            } catch {
                resolve(id, with: .failure(RPCError(code: RPCError.unavailable, message: "\(configuration.peekID) stopped reading: \(error.localizedDescription)")))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.resolve(id, with: .failure(RPCError(code: RPCError.timedOut, message: "\(self.configuration.peekID) did not answer \(method) within \(Int(timeout)) s.")))
            }
        }
    }

    private func resolve(_ id: Int, with result: Result<RPCMessage, Error>) {
        lock.lock()
        let continuation = pending.removeValue(forKey: id)
        lock.unlock()
        continuation?.resume(with: result)
    }

    private func launch() throws {
        lock.lock()
        defer { lock.unlock() }
        guard process?.isRunning != true else { return }
        try FileManager.default.createDirectory(at: configuration.dataFolder, withIntermediateDirectories: true)

        let process = Process()
        if let profile = configuration.sandboxProfile {
            process.executableURL = URL(fileURLWithPath: PeekSandbox.executable)
            process.arguments = ["-p", profile, configuration.executable.path] + configuration.arguments
        } else {
            process.executableURL = configuration.executable
            process.arguments = configuration.arguments
        }
        process.currentDirectoryURL = configuration.dataFolder
        process.environment = Self.environment(peekID: configuration.peekID, dataFolder: configuration.dataFolder,
                                               hostVersion: configuration.hostVersion)
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.received(data)
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.receivedError(data)
        }
        process.terminationHandler = { [weak self] finished in
            self?.exited(status: finished.terminationStatus)
        }
        try process.run()
        self.process = process
        self.stdin = input.fileHandleForWriting
        buffer.removeAll()
    }

    /// The environment a peek sees: no inherited secrets, just enough to run.
    static func environment(peekID: String, dataFolder: URL, hostVersion: String) -> [String: String] {
        let inherited = ProcessInfo.processInfo.environment
        var environment: [String: String] = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "HOME": inherited["HOME"] ?? NSHomeDirectory(),
            "LANG": inherited["LANG"] ?? "en_US.UTF-8",
            "MACPEEK_PEEK_ID": peekID,
            "MACPEEK_DATA_DIR": dataFolder.path,
            "MACPEEK_VERSION": hostVersion,
        ]
        if let tmp = inherited["TMPDIR"] { environment["TMPDIR"] = tmp }
        if let user = inherited["USER"] { environment["USER"] = user }
        return environment
    }

    private func received(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        if buffer.count > 8 * 1024 * 1024 {
            buffer.removeAll()
            appendLog("MacPeek: dropped an answer over 8 MB.")
        }
        lock.unlock()
        for line in lines where !line.allSatisfy({ $0 == 0x20 || $0 == 0x0D }) {
            guard let message = try? JSONDecoder().decode(RPCMessage.self, from: line) else {
                lock.lock()
                appendLog("MacPeek: ignored a line that is not JSON-RPC: \(String(decoding: line.prefix(200), as: UTF8.self))")
                lock.unlock()
                continue
            }
            guard !message.isRequest, let id = message.id?.intValue else { continue }
            resolve(id, with: .success(message))
        }
    }

    private func receivedError(_ data: Data) {
        lock.lock()
        errorBuffer.append(data)
        while let newline = errorBuffer.firstIndex(of: 0x0A) {
            appendLog(String(decoding: errorBuffer[errorBuffer.startIndex..<newline], as: UTF8.self))
            errorBuffer.removeSubrange(errorBuffer.startIndex...newline)
        }
        lock.unlock()
    }

    /// Call with `lock` held.
    private func appendLog(_ line: String) {
        logLines.append(line)
        if logLines.count > 200 { logLines.removeFirst(logLines.count - 200) }
    }

    private func exited(status: Int32) {
        lock.lock()
        let waiting = pending
        pending.removeAll()
        appendLog("MacPeek: the peek exited with status \(status).")
        stdin = nil
        let handlers = exitHandlers
        lock.unlock()
        for continuation in waiting.values {
            continuation.resume(throwing: RPCError(code: RPCError.unavailable, message: "\(configuration.peekID) exited (status \(status))."))
        }
        for handler in handlers { handler(status) }
    }

    /// Ends the process now.
    public func terminate() {
        lock.lock()
        let process = self.process
        lock.unlock()
        if let process, process.isRunning { process.terminate() }
    }
}

/// The macOS sandbox a peek runs in (`sandbox-exec`). It cannot filter by host name, so a peek that declares hosts gets
/// the network; one that declares none gets none. Writing is limited to the peek's data folder and temporary files.
public enum PeekSandbox {
    public static let executable = "/usr/bin/sandbox-exec"

    public static var isAvailable: Bool {
        #if os(macOS)
        return FileManager.default.isExecutableFile(atPath: executable)
        #else
        return false
        #endif
    }

    public static func profile(for manifest: PeekManifest, dataFolder: URL, peekFolder: URL) -> String {
        func quoted(_ path: String) -> String {
            "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        var lines = ["(version 1)", "(allow default)"]
        lines.append("(deny file-write*)")
        lines.append("(allow file-write* (subpath \(quoted(dataFolder.path))) (subpath \"/private/var/folders\") (subpath \"/private/tmp\") "
                     + "(literal \"/dev/null\") (literal \"/dev/stdout\") (literal \"/dev/stderr\") (literal \"/dev/tty\"))")
        // Folders the peek declared (and the person approved) in permissions.files: it may change files there.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for path in manifest.permissions.files {
            let expanded = path.hasPrefix("~") ? home + path.dropFirst() : path
            guard expanded.hasPrefix("/"), expanded != "/" else { continue }
            lines.append("(allow file-write* (subpath \(quoted(expanded))))")
        }
        lines.append("(deny file-write* (subpath \(quoted(peekFolder.path))))")
        if manifest.permissions.network.isEmpty {
            lines.append("(deny network-outbound)")
            lines.append("(allow network-outbound (remote unix-socket))")
        }
        return lines.joined(separator: "\n")
    }
}
