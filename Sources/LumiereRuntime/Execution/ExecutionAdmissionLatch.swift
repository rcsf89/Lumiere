import Foundation

/// A one-way, cancellation-aware admission. Unlike a bare detached Task,
/// its waiter cannot run the admitted operation before the controlling code
/// opens it. A retired admission is never reopened; waiting for a shared
/// monitor does not let one cancelled waiter cancel everyone else.
final class ExecutionAdmissionLatch<Value: Sendable>: @unchecked Sendable {
    private enum State { case pending, opened(Value), revoked }
    private enum Registration { case parked, immediate(Value?) }
    private let lock = NSLock()
    private var state: State = .pending
    private var waiters: [UUID: CheckedContinuation<Value?, Never>] = [:]

    /// Internal deterministic-test visibility, not an authority check.
    var waitingCount: Int { lock.withLock { waiters.count } }

    /// A step may register its cancellation before this monitor is opened,
    /// but never against a retired generation.
    var canRegister: Bool { lock.withLock { if case .revoked = state { return false }; return true } }

    func wait() async throws -> Value {
        let id = UUID()
        let value: Value? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let disposition: Registration = lock.withLock {
                    // Cancellation can arrive before registration, when
                    // onCancel had nothing yet to resume.
                    if Task.isCancelled { return .immediate(nil) }
                    switch state {
                    case .pending:
                        waiters[id] = continuation
                        return .parked
                    case let .opened(value):
                        return .immediate(value)
                    case .revoked:
                        return .immediate(nil)
                    }
                }
                if case let .immediate(value) = disposition {
                    continuation.resume(returning: value)
                }
            }
        } onCancel: { [self] in
            let waiter = lock.withLock { waiters.removeValue(forKey: id) }
            waiter?.resume(returning: nil)
        }
        guard let value else { throw CancellationError() }
        // Open followed by revoke before the worker resumes is still stale.
        try requireOpen()
        return value
    }

    /// Does not await, and never opens a revoked or previously opened latch.
    @discardableResult
    func open(_ value: Value) -> Bool {
        let released: [CheckedContinuation<Value?, Never>]? = lock.withLock {
            guard case .pending = state else { return nil }
            state = .opened(value)
            let current = Array(waiters.values)
            waiters.removeAll()
            return current
        }
        guard let released else { return false }
        for waiter in released { waiter.resume(returning: value) }
        return true
    }

    func requireOpen() throws {
        try Task.checkCancellation()
        guard lock.withLock({ if case .opened = state { return true }; return false }) else {
            throw CancellationError()
        }
        try Task.checkCancellation()
    }

    /// Releases every pending waiter and permanently retires the admission.
    func revoke() {
        let released = lock.withLock {
            state = .revoked
            let current = Array(waiters.values)
            waiters.removeAll()
            return current
        }
        for waiter in released { waiter.resume(returning: nil) }
    }
}
