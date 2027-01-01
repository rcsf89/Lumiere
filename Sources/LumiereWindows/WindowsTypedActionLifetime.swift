import Foundation

/// Owns the original physical-revision watcher demand for only a typed UIA
/// operation. The scope object may survive cancellation in a stuck native COM
/// provider, but the lease is dropped synchronously, even while that worker runs.
final class WindowsTypedActionLifetime: @unchecked Sendable {
    private let lock = NSLock()
    private var lease: WindowsInputActionLease?

    init(lease: WindowsInputActionLease) { self.lease = lease }

    func revoke() {
        // Never retire a watcher while holding the lifetime lock. An in-flight
        // synchronous verification may retain it briefly, never across COM.
        let retired = lock.withLock { () -> WindowsInputActionLease? in
            defer { lease = nil }
            return lease
        }
        withExtendedLifetime(retired) {}
    }

    func verify() throws {
        guard let original = lock.withLock({ lease }) else { throw CancellationError() }
        do { try original.verify() }
        catch { revoke(); throw error }
        guard lock.withLock({ lease === original }) else { throw CancellationError() }
    }

    /// A native read/callback receives only this weak immutable fence. It may
    /// temporarily borrow the lease for synchronous verification, but the
    /// closure cannot keep demand alive across an abandoned native operation.
    func fence() -> @Sendable () -> Bool {
        { [weak self] in
            guard let self else { return false }
            do { try self.verify(); return true }
            catch { return false }
        }
    }

    func run<Result: Sendable>(_ operation: @Sendable () async throws -> Result) async throws -> Result {
        try await withTaskCancellationHandler {
            defer { revoke() }
            try verify()
            return try await operation()
        } onCancel: { self.revoke() }
    }

    deinit { revoke() }
}
