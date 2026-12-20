import Foundation

/// Shared by `Bounded.run` and the work it runs: the work ticks as it makes progress and checks whether it should stop.
public final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var lastTick = Date()

    public init() {}

    public var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    /// The work read something: it is not stuck. Returns whether it should stop.
    @discardableResult
    public func tick() -> Bool {
        lock.lock(); defer { lock.unlock() }
        lastTick = Date()
        return stopped
    }

    var quietSince: Date {
        lock.lock(); defer { lock.unlock() }
        return lastTick
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        stopped = true
    }
}

/// Runs work that touches the disk, and gives up on it once it stops making progress. macOS can hold a read open for
/// ever (a folder behind a privacy prompt nobody answers, a cloud or network folder that never replies), and nothing can
/// interrupt that call. So the work runs on a thread of its own and ticks as it reads; after `idleLimit` seconds without
/// a tick the scan stops waiting, tells the work to stop, and goes on. A big folder that keeps reading is never cut off.
/// A thread stuck in the kernel stays parked until macOS answers; it holds no lock and its result is dropped.
public enum Bounded {
    private final class Box<T>: @unchecked Sendable { var value: T? }

    /// The work's result, or nil when it went `idleLimit` seconds without progress (or the calling task was cancelled).
    public static func run<T>(idleLimit: TimeInterval, _ work: @escaping @Sendable (StopFlag) -> T) -> T? {
        let flag = StopFlag()
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.value = work(flag)
            done.signal()
        }
        thread.name = "CleanPeek bounded read"
        thread.start()
        // Wait in short slices, so a cancelled scan stops waiting as soon as it is cancelled.
        while true {
            if done.wait(timeout: .now() + min(idleLimit, 0.25)) == .success { return box.value }
            if Task.isCancelled || Date().timeIntervalSince(flag.quietSince) >= idleLimit {
                flag.stop()
                // Finished in the same instant: keep the result.
                return done.wait(timeout: .now()) == .success ? box.value : nil
            }
        }
    }
}
