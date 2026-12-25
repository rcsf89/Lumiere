import Foundation

/// A task slot for exactly one session. Retiring it is terminal: a suspended
/// startup cannot leave a new monitor behind, or cancel its successor's.
/// No lock is held across an await or while invoking cancellation handlers.
final class WindowsSessionMonitorLifetime: @unchecked Sendable {
    private let lock = NSLock()
    private var retired = false
    private var task: Task<Void, Never>?

    func start(_ operation: @escaping @Sendable () async -> Void) -> Task<Void, Never>? {
        lock.withLock {
            guard !retired, task == nil else { return nil }
            let started = Task { await operation() }
            task = started
            return started
        }
    }

    func retire() {
        let owned = lock.withLock { () -> Task<Void, Never>? in
            retired = true
            defer { task = nil }
            return task
        }
        owned?.cancel()
    }
}
