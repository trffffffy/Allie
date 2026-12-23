import Foundation

/// Main-queue dispatch helpers that always enter the main actor.
enum MainThreadDispatch {
    static func async(_ work: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { work() }
            }
        }
    }

    static func asyncAfter(_ deadline: DispatchTime, _ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: deadline) {
            MainActor.assumeIsolated { work() }
        }
    }

    static func asyncAfter(_ delay: TimeInterval, _ work: @escaping @MainActor @Sendable () -> Void) {
        asyncAfter(.now() + delay, work)
    }
}

/// Runs blocking work on a dedicated DispatchQueue, off the cooperative pool,
/// with a deadline. Returns nil when the deadline passes first.
func withOffPoolBlockingOperation<T: Sendable>(
    on queue: DispatchQueue,
    deadline: TimeInterval? = nil,
    _ operation: @escaping @Sendable () -> T
) async -> T? {
    let gate = OffPoolDeadlineGate<T>()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            gate.install(continuation)
            queue.async {
                gate.finish(operation())
            }
            if let deadline {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + deadline) {
                    gate.timeout()
                }
            }
        }
    } onCancel: {
        gate.timeout()
    }
}

final class OffPoolDeadlineGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var finished = false

    func install(_ continuation: CheckedContinuation<T?, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            continuation.resume(returning: nil)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func finish(_ value: T) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }

    func timeout() {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: nil)
    }
}

func withCancellableDetachedOperation<T: Sendable>(
    priority: TaskPriority = .userInitiated,
    _ operation: @escaping @Sendable () async -> T
) async -> T {
    await Task.detached(priority: priority, operation: operation).value
}
