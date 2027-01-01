import Foundation
import Testing
@testable import LumiereRuntime

@Suite("One-way action and monitor startup admissions")
struct ExecutionAdmissionLatchTests {
    @Test(.timeLimit(.minutes(1)))
    func pendingWorkerCannotPassUntilExplicitOpen() async throws {
        let latch = ExecutionAdmissionLatch<Int>()
        let worker = Task { try await latch.wait() }
        #expect(await waitUntil { latch.waitingCount == 1 })
        #expect(throws: CancellationError.self) { try latch.requireOpen() }
        #expect(latch.open(42))
        #expect(!latch.open(43))
        #expect(try await worker.value == 42)
        #expect(latch.waitingCount == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancelledBeforeOpenNeverRunsOrWaitsForever() async {
        let latch = ExecutionAdmissionLatch<Int>()
        let worker = Task { try await latch.wait() }
        #expect(await waitUntil { latch.waitingCount == 1 })
        worker.cancel()
        await #expect(throws: CancellationError.self) { try await worker.value }
        #expect(latch.waitingCount == 0)
        // The controlling run revokes only its own start admission.
        latch.revoke()
        #expect(!latch.open(7))
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellingOneSharedMonitorWaiterDoesNotRetireTheOthers() async throws {
        let monitor = ExecutionAdmissionLatch<Int>()
        let first = Task { try await monitor.wait() }
        let second = Task { try await monitor.wait() }
        #expect(await waitUntil { monitor.waitingCount == 2 })
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(monitor.waitingCount == 1)
        #expect(monitor.open(91))
        #expect(try await second.value == 91)
        monitor.revoke()
        await #expect(throws: CancellationError.self) { try await monitor.wait() }
        #expect(!monitor.open(92))
    }

    @Test(.timeLimit(.minutes(1)))
    func retiredMonitorOrAlreadyRevokedDispatchCannotReleaseOldWorker() async throws {
        let retired = ExecutionAdmissionLatch<Void>(), current = ExecutionAdmissionLatch<Void>()
        let start = ExecutionAdmissionLatch<ExecutionAdmissionLatch<Void>>()
        let worker = Task {
            let monitor = try await start.wait()
            try monitor.requireOpen()
        }
        #expect(await waitUntil { start.waitingCount == 1 })
        #expect(retired.open(()))
        retired.revoke()
        #expect(current.open(()))
        #expect(start.open(retired))
        await #expect(throws: CancellationError.self) { try await worker.value }
        try current.requireOpen()
        #expect(!start.open(current)) // cannot borrow newer generation
    }
}
