import Foundation

/// Owns only the optional prefetched picture of one observation. Parent
/// cancellation retires that child even while the parent is awaiting an
/// unrelated reader or the child's value. No new request may reuse the slot.
final class ObserverPictureTask<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var retired = false
    private var task: Task<Value?, Never>?

    func start(_ operation: @escaping @Sendable () async -> Value?) -> Task<Value?, Never>? {
        lock.withLock {
            guard !retired, task == nil else { return nil }
            // Register under the same lock used by cancellation. The child
            // checks the slot after registration, before entering the source.
            let child = Task { [weak self] () -> Value? in
                guard self?.isCurrent == true, !Task.isCancelled else { return nil }
                let value = await operation()
                guard self?.isCurrent == true, !Task.isCancelled else { return nil }
                return value
            }
            task = child
            return child
        }
    }

    private var isCurrent: Bool { lock.withLock { !retired } }

    func cancel() {
        let pending = lock.withLock { () -> Task<Value?, Never>? in
            retired = true
            defer { task = nil }
            return task
        }
        // Never hold the owner lock while cancellation handlers run.
        pending?.cancel()
    }
}
