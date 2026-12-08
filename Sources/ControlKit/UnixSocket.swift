import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct SocketError: Error, Equatable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
    static func posix(_ what: String) -> SocketError { SocketError("\(what): \(String(cString: strerror(errno)))") }
}

/// One connected local socket, read and written a line at a time.
public final class SocketConnection: @unchecked Sendable {
    public let fd: Int32
    private var buffer = [UInt8]()
    private let writeLock = NSLock()
    private let closeLock = NSLock()
    private var closed = false

    init(fd: Int32) {
        self.fd = fd
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    deinit { close() }

    /// The next line without its newline; nil when the other side closed.
    public func readLine() -> String? {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[..<newline], as: UTF8.self)
                buffer.removeSubrange(...newline)
                return line
            }
            let count = chunk.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if count < 0 && errno == EINTR { continue }
            if count <= 0 {
                guard !buffer.isEmpty else { return nil }
                let line = String(decoding: buffer, as: UTF8.self)
                buffer.removeAll()
                return line
            }
            buffer.append(contentsOf: chunk[0..<count])
            if buffer.count > 16 * 1024 * 1024 { buffer.removeAll(); return nil }
        }
    }

    /// Writes `line` and a newline. Safe from several threads.
    @discardableResult
    public func write(line: String) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        var bytes = Array(line.utf8)
        bytes.append(0x0A)
        var offset = 0
        while offset < bytes.count {
            #if canImport(Darwin)
            let flags: Int32 = 0
            #else
            let flags = Int32(MSG_NOSIGNAL)
            #endif
            let sent = bytes[offset...].withUnsafeBytes { send(fd, $0.baseAddress, $0.count, flags) }
            if sent < 0 && errno == EINTR { continue }
            if sent <= 0 { return false }
            offset += sent
        }
        return true
    }

    /// The user id of the process on the other end.
    public var peerUID: uid_t? {
        #if canImport(Darwin)
        var uid: uid_t = 0, gid: gid_t = 0
        return getpeereid(fd, &uid, &gid) == 0 ? uid : nil
        #else
        var credentials = PeerCredentials()
        var length = socklen_t(MemoryLayout<PeerCredentials>.size)
        return getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &credentials, &length) == 0 ? credentials.uid : nil
        #endif
    }

    public func close() {
        closeLock.lock(); defer { closeLock.unlock() }
        guard !closed else { return }
        closed = true
        shutdown(fd, Int32(SHUT_RDWR))
        #if canImport(Darwin)
        Darwin.close(fd)
        #else
        Glibc.close(fd)
        #endif
    }

    /// Connects to a listening socket at `path`.
    public static func connect(path: String) throws -> SocketConnection {
        let fd = socket(AF_UNIX, Int32(socketStream), 0)
        guard fd >= 0 else { throw SocketError.posix("socket") }
        var address = try makeAddress(path)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                #if canImport(Darwin)
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                #else
                Glibc.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                #endif
            }
        }
        guard result == 0 else {
            let error = SocketError.posix("connect \(path)")
            _ = closeFD(fd)
            throw error
        }
        return SocketConnection(fd: fd)
    }
}

#if !canImport(Darwin)
/// Linux `struct ucred` (Glibc hides it without _GNU_SOURCE).
private struct PeerCredentials { var pid: pid_t = 0; var uid: uid_t = 0; var gid: gid_t = 0 }
#endif

#if canImport(Darwin)
let socketStream = SOCK_STREAM
#else
let socketStream = Int32(SOCK_STREAM.rawValue)
#endif

@discardableResult
func closeFD(_ fd: Int32) -> Int32 {
    #if canImport(Darwin)
    return Darwin.close(fd)
    #else
    return Glibc.close(fd)
    #endif
}

func makeAddress(_ path: String) throws -> sockaddr_un {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard bytes.count < capacity else { throw SocketError("Socket path is too long (\(bytes.count) bytes): \(path)") }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: bytes)
        raw[bytes.count] = 0
    }
    return address
}

/// Listens on a local (unix domain) socket readable only by this user, and accepts only this user's processes.
/// Nothing listens on the network.
public final class UnixSocketServer: @unchecked Sendable {
    public let path: String
    private let onConnection: @Sendable (SocketConnection) -> Void
    private var fd: Int32 = -1
    private let lock = NSLock()
    private var running = false

    public init(path: String, onConnection: @escaping @Sendable (SocketConnection) -> Void) {
        self.path = path
        self.onConnection = onConnection
    }

    deinit { stop() }

    public func start() throws {
        lock.lock(); defer { lock.unlock() }
        guard !running else { return }
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(path)
        let fd = socket(AF_UNIX, Int32(socketStream), 0)
        guard fd >= 0 else { throw SocketError.posix("socket") }
        var address = try makeAddress(path)
        let previousMask = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previousMask)
        guard bound == 0 else { let error = SocketError.posix("bind \(path)"); closeFD(fd); throw error }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else { let error = SocketError.posix("listen"); closeFD(fd); throw error }
        self.fd = fd
        running = true
        let thread = Thread { [weak self] in self?.acceptLoop(fd) }
        thread.name = "MacPeek control socket"
        thread.start()
    }

    private func acceptLoop(_ listener: Int32) {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            let connection = SocketConnection(fd: client)
            guard connection.peerUID == getuid() else {
                connection.close()
                continue
            }
            let handler = onConnection
            let thread = Thread { handler(connection) }
            thread.name = "MacPeek control connection"
            thread.start()
        }
    }

    public func stop() {
        lock.lock(); defer { lock.unlock() }
        guard running else { return }
        running = false
        shutdown(fd, Int32(SHUT_RDWR))
        closeFD(fd)
        fd = -1
        unlink(path)
    }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }
}

/// Serves MCP on the control socket: each connection is one agent session.
public final class ControlServer: @unchecked Sendable {
    public static var defaultSocketPath: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("MacPeek/control.sock").path
    }

    private var server: UnixSocketServer?
    private let makeSession: @Sendable () -> MCPServer
    public let path: String
    private let lock = NSLock()
    private var connections = 0
    public var onConnectionsChanged: (@Sendable (Int) -> Void)?

    public init(path: String = ControlServer.defaultSocketPath, makeSession: @escaping @Sendable () -> MCPServer) {
        self.path = path
        self.makeSession = makeSession
    }

    public func start() throws {
        let server = UnixSocketServer(path: path) { [weak self] connection in self?.serve(connection) }
        try server.start()
        self.server = server
    }

    public func stop() {
        server?.stop()
        server = nil
    }

    public var isRunning: Bool { server?.isRunning ?? false }

    public var connectionCount: Int {
        lock.lock(); defer { lock.unlock() }
        return connections
    }

    private func changeConnections(by delta: Int) {
        lock.lock(); connections += delta; let count = connections; lock.unlock()
        onConnectionsChanged?(count)
    }

    private func serve(_ connection: SocketConnection) {
        changeConnections(by: 1)
        defer { changeConnections(by: -1) }
        let session = makeSession()
        let group = DispatchGroup()
        while let line = connection.readLine() {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            group.enter()
            Task.detached {
                if let answer = await session.handle(line: line) { connection.write(line: answer) }
                group.leave()
            }
        }
        group.wait()
        connection.close()
    }
}
