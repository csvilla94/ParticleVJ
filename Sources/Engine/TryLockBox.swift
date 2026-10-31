import os

/// A value shared between threads where one side must never block.
/// Writers on the main thread may wait briefly; the render thread only uses the
/// `try` variants and keeps its last copy when the lock is busy.
final class TryLockBox<Value>: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<Value>

    init(_ value: Value) {
        lock = OSAllocatedUnfairLock(initialState: value)
    }

    /// Blocking access. Main thread / UI only.
    func get() -> Value { lock.withLock { $0 } }
    func set(_ value: Value) { lock.withLock { $0 = value } }
    func mutate(_ body: @Sendable (inout Value) -> Void) { lock.withLock { body(&$0) } }
    /// Blocking read-modify-write that returns a result (e.g. MIDI's queue: append, and say
    /// whether a flush still needs scheduling, in one step). Not for the render thread.
    func update<R: Sendable>(_ body: @Sendable (inout Value) -> R) -> R { lock.withLock { body(&$0) } }

    /// Non-blocking access for the render thread. Returns nil if the lock is held.
    func tryGet() -> Value? { lock.withLockIfAvailable { $0 } }
    @discardableResult
    func trySet(_ value: Value) -> Bool { lock.withLockIfAvailable { $0 = value } != nil }
    /// Swaps in `value` and returns the old one, or nil (no change) if the lock is held.
    func tryExchange(_ value: Value) -> Value? {
        lock.withLockIfAvailable { current in
            let old = current
            current = value
            return old
        }
    }
}
