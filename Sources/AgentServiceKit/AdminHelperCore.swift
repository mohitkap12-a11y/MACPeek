import Foundation
import PrivilegedOpsKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What the root helper does with one request, apart from sockets and processes, so every decision is tested: the
/// version, the root-only policy switch, the fixed plan, the sudo window around a cask, and the cleanup that always runs.
public struct AdminExecutor: Sendable {
    public struct StepOutcome: Equatable, Sendable {
        public let status: Int32
        public let output: String
        public init(status: Int32, output: String) {
            self.status = status
            self.output = output
        }
    }

    /// Read again for every request: turning admin installs off takes effect at once.
    public var policy: @Sendable () -> AdminPolicy?
    public var tools: @Sendable () -> AdminTools
    /// Writes the sudoers window for a user (checked with `visudo`); nil when it worked, else why not.
    public var openSudoWindow: @Sendable (String) -> String?
    public var closeSudoWindow: @Sendable () -> Void
    public var runStep: @Sendable (AdminStep, _ isCancelled: @escaping @Sendable () -> Bool) -> StepOutcome
    public var log: @Sendable (String) -> Void
    /// What a request is told while admin installs are off: how to turn them on, which differs between the agent and
    /// MacPeek.app.
    public var turnedOffMessage: String

    public init(policy: @escaping @Sendable () -> AdminPolicy?, tools: @escaping @Sendable () -> AdminTools,
                openSudoWindow: @escaping @Sendable (String) -> String?, closeSudoWindow: @escaping @Sendable () -> Void,
                runStep: @escaping @Sendable (AdminStep, @escaping @Sendable () -> Bool) -> StepOutcome,
                log: @escaping @Sendable (String) -> Void = { _ in }, turnedOffMessage: String = AdminExecutor.turnedOff) {
        self.turnedOffMessage = turnedOffMessage
        self.policy = policy
        self.tools = tools
        self.openSudoWindow = openSudoWindow
        self.closeSudoWindow = closeSudoWindow
        self.runStep = runStep
        self.log = log
    }

    public static let turnedOff = "Admin installs are turned off on this Mac. Its admin can turn them on: sudo macpeek-agent set admin-installs on"

    public func perform(_ request: AdminRequest, emit: @escaping @Sendable (AdminEvent) -> Void,
                        isCancelled: @escaping @Sendable () -> Bool) -> AdminResult {
        guard request.version == AdminRequest.currentVersion else {
            return .failed("This Mac's admin helper speaks version \(AdminRequest.currentVersion); update macpeek-agent.")
        }
        guard let policy = policy(), policy.enabled else { return .failed(turnedOffMessage) }
        let plan: AdminPlan
        switch AdminPlanner.plan(request.task, user: policy.user, tools: tools()) {
        case .success(let value): plan = value
        case .failure(let refusal): return .failed(refusal.description)
        }
        log("admin: \(request.task.title) for \(request.requestedBy)")
        if let user = plan.sudoWindowUser {
            if let problem = openSudoWindow(user) { return .failed("Could not allow sudo for the install: \(problem)") }
        }
        defer {
            if plan.sudoWindowUser != nil { closeSudoWindow() }
            for step in plan.cleanup { _ = runStep(step, { false }) }
        }
        var output = ""
        for step in plan.steps {
            if isCancelled() { return .failed("Cancelled.") }
            emit(.progress(step.summary))
            let outcome = runStep(step, isCancelled)
            output += outcome.output
            if isCancelled() { return .failed("Cancelled.", output: AdminOutcome.tail(output)) }
            guard outcome.status == 0 else {
                let result = AdminResult.failed(AdminOutcome.failure(request.task, output: output), output: AdminOutcome.tail(output))
                log("admin: \(request.task.title): failed (\(outcome.status))")
                return result
            }
        }
        log("admin: \(request.task.title): done")
        return AdminResult(ok: true, message: AdminOutcome.success(request.task, output: output))
    }
}

/// The helper's Unix socket: one connection at a time (one admin task at a time on a Mac), each one JSON request line
/// answered by progress lines and one result line. `authorize` checks who connected before anything is read.
public final class AdminSocketServer: @unchecked Sendable {
    private let path: String
    private let ownerUID: UInt32
    private let groupID: UInt32
    private let mode: UInt16
    private let authorize: @Sendable (Int32) -> String?
    private let executor: AdminExecutor
    private var listener: Int32 = -1

    /// The socket is `ownerUID`:`groupID` with `mode`: 0600 for the agent's user only; MacPeek.app's helper uses 0660
    /// with the admin group, and checks each peer.
    public init(path: String, ownerUID: UInt32, groupID: UInt32 = 0, mode: UInt16 = 0o600,
                authorize: @escaping @Sendable (Int32) -> String?, executor: AdminExecutor) {
        self.path = path
        self.ownerUID = ownerUID
        self.groupID = groupID
        self.mode = mode
        self.authorize = authorize
        self.executor = executor
    }

    /// Creates the socket, readable and writable by its owner (and group, with mode 0660) only.
    public func bind() throws {
        unlink(path)
        let fd = socket(AF_UNIX, AdminSocket.streamType, 0)
        guard fd >= 0 else { throw AdminRefusal("socket: \(String(cString: strerror(errno)))") }
        guard AdminSocket.withAddress(path, { bindAddress($0, $1, fd) }) == 0 else {
            close(fd)
            throw AdminRefusal("bind \(path): \(String(cString: strerror(errno)))")
        }
        _ = chmod(path, mode_t(mode))
        if getuid() == 0 { _ = chown(path, ownerUID, groupID) }
        guard listen(fd, 4) == 0 else { close(fd); throw AdminRefusal("listen: \(String(cString: strerror(errno)))") }
        listener = fd
    }

    private func bindAddress(_ address: UnsafePointer<sockaddr>, _ length: socklen_t, _ fd: Int32) -> Int32 {
        #if canImport(Darwin)
        return Darwin.bind(fd, address, length)
        #else
        return Glibc.bind(fd, address, length)
        #endif
    }

    /// Serves until `stop`; returns when the listener closes.
    public func serve() {
        while listener >= 0 {
            let connection = accept(listener, nil, nil)
            if connection < 0 {
                if errno == EINTR { continue }
                return
            }
            AdminSocket.ignoreBrokenPipe(connection)
            handle(connection)
            close(connection)
        }
    }

    public func stop() {
        let fd = listener
        listener = -1
        if fd >= 0 { shutdown(fd, Int32(SHUT_RDWR)); close(fd) }
        unlink(path)
    }

    private func handle(_ fd: Int32) {
        AdminSocket.setReceiveTimeout(fd, seconds: 10)
        let refusal = authorize(fd)
        // Read the request even from a refused peer (nothing in it is acted on), so the answer follows the request
        // and the peer's send never races our close.
        var buffer = Data()
        var request: AdminRequest?
        do {
            while request == nil {
                guard let chunk = AdminSocket.read(fd) else { break }
                buffer.append(chunk)
                request = try AdminLine.decodeLines(AdminRequest.self, from: &buffer).first
            }
        } catch {
            if refusal == nil {
                AdminSocket.send(AdminEvent.finished(.failed("The request was not understood.")), on: fd)
                return
            }
        }
        if let refusal {
            executor.log("admin: refused a connection: \(refusal)")
            AdminSocket.send(AdminEvent.finished(.failed("Refused: \(refusal)")), on: fd)
            return
        }
        guard let request else { return }
        AdminSocket.setReceiveTimeout(fd, seconds: 0)
        // The client closing the connection is how a batch is cancelled: watch for it while the task runs.
        let watcher = HangupWatcher(fd: fd)
        watcher.start()
        let result = executor.perform(request, emit: { AdminSocket.send($0, on: fd) }, isCancelled: { watcher.hungUp })
        watcher.stop()
        AdminSocket.send(AdminEvent.finished(result), on: fd)
    }
}

/// Sets a flag once the other end of a connection hangs up.
final class HangupWatcher: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var flag = false
    private var running = true

    init(fd: Int32) { self.fd = fd }

    var hungUp: Bool { lock.lock(); defer { lock.unlock() }; return flag }

    func start() {
        Thread.detachNewThread { [self] in
            while true {
                lock.lock(); let keepGoing = running; lock.unlock()
                guard keepGoing else { return }
                var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&entry, 1, 250)
                guard ready > 0 else { continue }
                var byte: UInt8 = 0
                let peeked = recv(fd, &byte, 1, Int32(MSG_PEEK))
                if peeked <= 0 || entry.revents & Int16(POLLHUP) != 0 {
                    lock.lock(); flag = true; lock.unlock()
                    return
                }
                // Anything sent after the request is ignored; wait a little so a chatty client can't spin this.
                usleep(250_000)
            }
        }
    }

    func stop() { lock.lock(); running = false; lock.unlock() }
}

/// Socket helpers shared by the helper and its client.
public enum AdminSocket {
    #if canImport(Darwin)
    static let streamType = SOCK_STREAM
    #else
    static let streamType = Int32(SOCK_STREAM.rawValue)
    #endif

    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        #if canImport(Darwin)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        let bytes = Array(path.utf8.prefix(MemoryLayout.size(ofValue: address.sun_path) - 1))
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func setReceiveTimeout(_ fd: Int32, seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Up to 4 KB, or nil at the end of the stream, on an error or a timeout.
    static func read(_ fd: Int32) -> Data? {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = recv(fd, &bytes, bytes.count, 0)
        guard count > 0 else { return nil }
        return Data(bytes[0..<count])
    }

    @discardableResult
    static func send<Value: Encodable>(_ value: Value, on fd: Int32) -> Bool {
        guard let data = try? AdminLine.encode(value) else { return false }
        return data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                #if canImport(Darwin)
                let sent = Darwin.send(fd, raw.baseAddress! + offset, raw.count - offset, 0)
                #else
                let sent = Glibc.send(fd, raw.baseAddress! + offset, raw.count - offset, Int32(MSG_NOSIGNAL))
                #endif
                if sent <= 0 { return false }
                offset += sent
            }
            return true
        }
    }

    /// Writing to a peer that hung up must fail with EPIPE, not kill the process. Linux passes MSG_NOSIGNAL per send.
    static func ignoreBrokenPipe(_ fd: Int32) {
        #if canImport(Darwin)
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    /// Connects to the helper; -1 when it isn't there.
    static func connect(_ path: String) -> Int32 {
        let fd = socket(AF_UNIX, streamType, 0)
        guard fd >= 0 else { return -1 }
        ignoreBrokenPipe(fd)
        #if canImport(Darwin)
        let result = withAddress(path) { Darwin.connect(fd, $0, $1) }
        #else
        let result = withAddress(path) { Glibc.connect(fd, $0, $1) }
        #endif
        guard result == 0 else { close(fd); return -1 }
        return fd
    }
}

/// The agent's side: asks the root helper over its socket. Cancelling the Swift task closes the connection, which stops
/// the task on the helper.
public struct SocketAdminRunner: AdminRunning {
    let socketPath: String
    let available: @Sendable () -> Bool
    let notRunning: String

    /// The agent's helper: on while its root-only policy file says so.
    public init(socketPath: String, policyFile: URL) {
        self.init(socketPath: socketPath,
                  isAvailable: { AdminPolicy.load(from: policyFile)?.enabled == true },
                  notRunning: "This Mac's admin helper isn't running. Its admin can start it: sudo macpeek-agent set admin-installs on")
    }

    /// Any helper: `isAvailable` says whether it is switched on; the socket must be there too.
    public init(socketPath: String, isAvailable: @escaping @Sendable () -> Bool, notRunning: String) {
        self.socketPath = socketPath
        self.available = isAvailable
        self.notRunning = notRunning
    }

    public func isAvailable() async -> Bool {
        available() && FileManager.default.fileExists(atPath: socketPath)
    }

    public func run(_ task: AdminTask, requestedBy: String, progress: @escaping @Sendable (String) async -> Void) async -> AdminResult {
        let fd = AdminSocket.connect(socketPath)
        guard fd >= 0 else {
            return .failed(notRunning)
        }
        let connection = Connection(fd: fd)
        defer { connection.close() }
        // A helper that refuses this peer answers and closes without reading, so the send can fail with EPIPE while its
        // answer is already waiting to be read: read it before deciding the helper couldn't be reached.
        let sent = AdminSocket.send(AdminRequest(task: task, requestedBy: requestedBy), on: fd)
        let (stream, continuation) = AsyncStream.makeStream(of: AdminEvent.self)
        let reader = Thread { [connection] in
            var buffer = Data()
            while let chunk = connection.read() {
                buffer.append(chunk)
                guard let events = try? AdminLine.decodeLines(AdminEvent.self, from: &buffer) else { break }
                for event in events { continuation.yield(event) }
            }
            continuation.finish()
        }
        return await withTaskCancellationHandler {
            reader.start()
            for await event in stream {
                switch event {
                case .progress(let line): await progress(line)
                case .finished(let result): return result
                }
            }
            if Task.isCancelled { return .failed("Cancelled.") }
            return sent ? .failed("The admin helper stopped before it finished.") : .failed("Could not reach this Mac's admin helper.")
        } onCancel: {
            connection.hangUp()
        }
    }

    /// One socket, closed once.
    final class Connection: @unchecked Sendable {
        private var fd: Int32
        private let lock = NSLock()
        init(fd: Int32) { self.fd = fd }

        func read() -> Data? {
            lock.lock(); let current = fd; lock.unlock()
            guard current >= 0 else { return nil }
            return AdminSocket.read(current)
        }

        func hangUp() {
            lock.lock(); defer { lock.unlock() }
            if fd >= 0 { shutdown(fd, Int32(SHUT_RDWR)) }
        }

        func close() {
            lock.lock(); defer { lock.unlock() }
            if fd >= 0 {
                #if canImport(Darwin)
                Darwin.close(fd)
                #else
                Glibc.close(fd)
                #endif
                fd = -1
            }
        }
    }
}
