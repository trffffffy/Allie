import Foundation

/// Runs synchronous AppKit work on the main actor and returns its result to
/// the caller. Vela uses this for AppKit callbacks that may arrive off-main.
@inline(__always)
func withMainThreadIsolation<Value>(_ operation: @MainActor () throws -> Value) rethrows -> Value {
    if Thread.isMainThread {
        return try MainActor.assumeIsolated(operation)
    }
    return try DispatchQueue.main.sync {
        try MainActor.assumeIsolated(operation)
    }
}
