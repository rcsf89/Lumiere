import Foundation
import Dispatch

/// Time out the caller, not the native COM provider. The lane remains occupied
/// until the actual read exits. A hung provider can strand one worker, never
/// an expanding pool of workers or a queue of reads from retired turns.
final class WindowsSnapshotReadLane: @unchecked Sendable {
    enum Failure: Error, Equatable { case occupied, deadline }
    static let shared = WindowsSnapshotReadLane()
    static let visualMaskOnly = WindowsSnapshotReadLane()
    typealias Job = @Sendable () -> Void
    struct Runtime: Sendable {
        let now: @Sendable () -> DispatchTime
        let arm: @Sendable (DispatchTime, @escaping Job) -> Void
        let enqueue: @Sendable (@escaping Job) -> Void

        static func live(label: String = "lumiere.windows.uia.snapshot") -> Self {
            let queue = DispatchQueue(label: label, qos: .userInitiated)
            return Self(now: { .now() }, arm: { deadline, job in
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: deadline, execute: job)
            }, enqueue: { job in queue.async(execute: job) })
        }
    }

    private let runtime: Runtime
    init(runtime: Runtime = .live()) { self.runtime = runtime }
    private let lock = NSLock()
    private var occupied = false

    private final class Ticket<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value, any Error>?
        private var closed = false

        // Registration can race cancellation before the continuation exists.
        func register(_ value: CheckedContinuation<Value, any Error>) -> Bool {
            lock.withLock {
                guard !closed else { return false }
                continuation = value
                return true
            }
        }
        var pending: Bool { lock.withLock { !closed } }
        func finish(_ result: Result<Value, any Error>) {
            let waiter = lock.withLock { () -> CheckedContinuation<Value, any Error>? in
                guard !closed else { return nil }
                closed = true
                defer { continuation = nil }
                return continuation
            }
            waiter?.resume(with: result)
        }
    }

    /// The caller's continuation and monotonic deadline are the worker's
    /// own fence. A DispatchQueue closure has no inherited Swift task.
    struct WorkerPermit: Sendable {
        fileprivate let check: @Sendable () throws -> Void
        func verify() throws { try check() }
    }

    private final class WorkerLifetime: @unchecked Sendable {
        private let lock = NSLock()
        private var active = true
        var pending: Bool { lock.withLock { active } }
        func retire() { lock.withLock { active = false } }
    }

    func read<Value: Sendable>(within budget: DispatchTimeInterval = .seconds(2),
                               _ body: @escaping @Sendable () throws -> Value) async throws -> Value {
        // Keep ordinary readers' clock checks and result behavior unchanged.
        try await perform(within: budget) { _, _ in try body() }
    }

    /// Same occupied slot and waiter semantics as `read`, with an explicit
    /// non-renewable fence for synchronous bodies that make multiple native
    /// calls. The body must check that fence before each sensitive stage.
    func readFenced<Value: Sendable>(within budget: DispatchTimeInterval = .seconds(2),
            _ body: @escaping @Sendable (WorkerPermit) throws -> Value) async throws -> Value {
        let now = runtime.now
        return try await perform(within: budget) { ticket, deadline in
            let lifetime = WorkerLifetime()
            let permit = WorkerPermit { [weak ticket, weak lifetime] in
                // A saved permit cannot escape the current job. The deadline
                // can expire even if its independent timer hasn't fired yet.
                guard let ticket, ticket.pending, lifetime?.pending == true else { throw CancellationError() }
                guard now() < deadline else { throw Failure.deadline }
            }
            defer { lifetime.retire() }
            try permit.verify()
            let value = try body(permit)
            try permit.verify()
            return value
        }
    }

    private func perform<Value: Sendable>(within budget: DispatchTimeInterval,
            _ body: @escaping @Sendable (Ticket<Value>, DispatchTime) throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        guard lock.withLock({
            guard !occupied else { return false }
            occupied = true
            return true
        }) else { throw Failure.occupied }
        let ticket = Ticket<Value>()
        let deadline = runtime.now() + budget
        let value: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                guard ticket.register(waiter) else {
                    lock.withLock { occupied = false }
                    waiter.resume(throwing: CancellationError())
                    return
                }
                // Independent of the native worker and the Swift cooperative executor.
                runtime.arm(deadline) { [weak ticket] in
                    ticket?.finish(.failure(Failure.deadline))
                }
                runtime.enqueue { [self] in
                    let result: Result<Value, any Error>
                    if ticket.pending, runtime.now() < deadline {
                        result = Result { try body(ticket, deadline) }
                    } else {
                        result = .failure(Failure.deadline)
                    }
                    lock.withLock { occupied = false }
                    ticket.finish(runtime.now() >= deadline ? .failure(Failure.deadline) : result)
                }
            }
        } onCancel: { ticket.finish(.failure(CancellationError())) }
        try Task.checkCancellation()
        return value
    }
}
