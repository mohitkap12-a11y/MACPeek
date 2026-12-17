#if canImport(IOKit)
import Foundation
import IOKit
import IOKit.pwr_mgt

/// Tells the relay this Mac is about to sleep, so a MacPeek Remote offline watch that ignores sleep stays quiet while it
/// is asleep (docs/remote.md, "Relay"). Uses IOKit's system power notifications, which reach both MacPeek.app and
/// `macpeek-agent` (a daemon with no window server). macOS waits for the answer before sleeping, so `willSleep` gets at
/// most `allowance` seconds; then sleep goes ahead whether or not the message was sent.
public final class SystemSleepWatcher: @unchecked Sendable {
    /// How long macOS is held while the sleep notice is sent.
    public static let allowance: TimeInterval = 1

    // kIOMessageCanSystemSleep and kIOMessageSystemWillSleep (IOKit/IOMessage.h); the macros do not import into Swift.
    private static let canSystemSleep: UInt32 = 0xE000_0270
    private static let systemWillSleep: UInt32 = 0xE000_0280

    private let queue = DispatchQueue(label: "MacPeek.RemoteAgent.Sleep")
    private let willSleep: @Sendable () async -> Void
    private var root: io_connect_t = 0
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0

    public init(willSleep: @escaping @Sendable () async -> Void) {
        self.willSleep = willSleep
    }

    deinit { stop() }

    public func start() {
        guard root == 0 else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        root = IORegisterForSystemPower(context, &port, { context, _, messageType, argument in
            guard let context else { return }
            Unmanaged<SystemSleepWatcher>.fromOpaque(context).takeUnretainedValue().handle(messageType, argument)
        }, &notifier)
        guard root != 0, let port else { return }
        IONotificationPortSetDispatchQueue(port, queue)
    }

    public func stop() {
        guard root != 0 else { return }
        IODeregisterForSystemPower(&notifier)
        IOServiceClose(root)
        if let port { IONotificationPortDestroy(port) }
        root = 0
        port = nil
        notifier = 0
    }

    private func handle(_ messageType: natural_t, _ argument: UnsafeMutableRawPointer?) {
        let token = Int(bitPattern: argument)
        switch messageType {
        case Self.canSystemSleep:
            IOAllowPowerChange(root, token)
        case Self.systemWillSleep:
            let root = root
            let answered = Answered()
            let allow = { if answered.claim() { IOAllowPowerChange(root, token) } }
            queue.asyncAfter(deadline: .now() + Self.allowance) { allow() }
            let willSleep = willSleep
            let queue = queue
            Task {
                await willSleep()
                queue.async { allow() }
            }
        default:
            break
        }
    }
}

/// Makes sure macOS is answered once, by whichever comes first: the notice sent, or the allowance running out.
private final class Answered: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
#endif
