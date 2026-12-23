import Foundation

/// A checked continuation whose completion can race across callbacks. The first
/// result wins and later completion attempts are ignored.
struct OneShotContinuation<Value, Failure: Error>: @unchecked Sendable {
    private let state: State

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value, Failure>?

        init(_ continuation: CheckedContinuation<Value, Failure>) {
            self.continuation = continuation
        }

        var isResumed: Bool {
            lock.lock()
            defer { lock.unlock() }
            return continuation == nil
        }

        @discardableResult
        func resume(with result: Result<Value, Failure>) -> Bool {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            guard let continuation else { return false }
            continuation.resume(with: result)
            return true
        }
    }

    init(_ continuation: CheckedContinuation<Value, Failure>) {
        state = State(continuation)
    }

    var isResumed: Bool { state.isResumed }

    @discardableResult
    func resume(returning value: Value) -> Bool {
        state.resume(with: .success(value))
    }

    func resume() where Value == Void {
        _ = resume(returning: ())
    }

    @discardableResult
    func resume(throwing error: Failure) -> Bool where Failure == any Error {
        state.resume(with: .failure(error))
    }
}

func withOneShotContinuation<Value>(
    _ operation: (OneShotContinuation<Value, Never>) -> Void
) async -> Value {
    await withCheckedContinuation { continuation in
        operation(OneShotContinuation(continuation))
    }
}

func withOneShotThrowingContinuation<Value>(
    _ operation: (OneShotContinuation<Value, any Error>) -> Void
) async throws -> Value {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, any Error>) in
        operation(OneShotContinuation(continuation))
    }
}
