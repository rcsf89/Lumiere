import Foundation

private actor Counter {
    var count = 0
    func increment() { count += 1 }
}

@main
struct AdmissionSmoke {
    static func waitFor(_ latch: ExecutionAdmissionLatch<Int>, count: Int) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while latch.waitingCount != count {
            precondition(ContinuousClock.now < deadline, "waiter registration did not settle")
            await Task.yield()
        }
    }

    static func main() async throws {
        let latch = ExecutionAdmissionLatch<Int>(), counter = Counter()
        let normal = Task {
            let value = try await latch.wait()
            await counter.increment()
            return value
        }
        await waitFor(latch, count: 1)
        let countBefore = await counter.count; precondition(countBefore == 0)
        precondition(latch.open(42) && !latch.open(43))
        let normalValue = try await normal.value; precondition(normalValue == 42)
        let countAfter = await counter.count; precondition(countAfter == 1)
        precondition(latch.waitingCount == 0)

        // Parent cancellation races registration. No released worker or
        // orphaned waiter may survive, regardless of scheduling.
        for _ in 0..<50 {
            let stop = ExecutionAdmissionLatch<Int>(), stoppedCount = Counter()
            let pending = Task {
                let v = try await stop.wait()
                await stoppedCount.increment()
                return v
            }
            pending.cancel()
            do { _ = try await pending.value; preconditionFailure("cancelled worker dispatched") }
            catch is CancellationError {}
            let didStop = await stoppedCount.count; precondition(didStop == 0)
            precondition(stop.waitingCount == 0)
            stop.revoke()
            precondition(!stop.open(1))
        }

        let shared = ExecutionAdmissionLatch<Int>()
        let a = Task { try await shared.wait() }, b = Task { try await shared.wait() }
        await waitFor(shared, count: 2)
        a.cancel()
        do { _ = try await a.value; preconditionFailure("cancelled monitor waiter released") }
        catch is CancellationError {}
        precondition(shared.waitingCount == 1)
        precondition(shared.open(17))
        let sharedValue = try await b.value; precondition(sharedValue == 17)

        let old = ExecutionAdmissionLatch<Int>()
        let stale = Task { try await old.wait() }
        await waitFor(old, count: 1)
        old.revoke()
        do { _ = try await stale.value; preconditionFailure("revoked old monitor reopened") }
        catch is CancellationError {}
        precondition(!old.canRegister && !old.open(9) && old.waitingCount == 0)
        let fresh = ExecutionAdmissionLatch<Int>()
        precondition(fresh.open(10))
        let freshValue = try await fresh.wait(); precondition(freshValue == 10)
        do { _ = try await old.wait(); preconditionFailure("old monitor borrowed new permit") }
        catch is CancellationError {}

        let ready = ExecutionAdmissionLatch<Int>()
        precondition(ready.open(11))
        ready.revoke()
        do { _ = try await ready.wait(); preconditionFailure("opened then revoked permit survived") }
        catch is CancellationError {}
        print("54 deterministic startup admission scenarios passed (50 cancellation interleavings)")
    }
}
