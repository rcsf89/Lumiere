import Foundation
import Dispatch

/// Time out the caller, not the native COM provider. The lane remains occupied
/// until the actual read exits. A hung provider can strand one worker, never
/// an expanding pool of workers or a queue of reads from retired turns.
final class WindowsSnapshotReadLane: @unchecked Sendable {
    enum Failure: Error, Equatable { case occupied, deadline }
    static let shared = WindowsSnapshotReadLane()
    typealias Job = @Sendable () -> Void
    struct Runtime: Sendable {
        let now: @Sendable () -> DispatchTime
        let arm: @Sendable (DispatchTime, @escaping Job) -> Void
        let enqueue: @Sendable (@escaping Job) -> Void

        static func live() -> Self {
            let queue = DispatchQueue(label: "lumiere.windows.uia.snapshot", qos: .userInitiated)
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

    func read<Value: Sendable>(within budget: DispatchTimeInterval = .seconds(2),
                               _ body: @escaping @Sendable () throws -> Value) async throws -> Value {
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
                        result = Result { try body() }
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
