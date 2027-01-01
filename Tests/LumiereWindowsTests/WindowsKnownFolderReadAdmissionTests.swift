import Foundation
import Dispatch
import Testing
@testable import LumiereWindows

/// Actual read lane and input hub, fake hook backend and fake native metadata
/// read. No COM, input, screen or folder path is accessed by these tests.
@Suite("Known-folder worker-entry admission and weak lease lifetime")
struct WindowsKnownFolderReadAdmissionTests {
    private final class FakeNative: @unchecked Sendable {
        private let lock = NSLock()
        private var contexts: [WindowsUserActivityHub.Context] = []
        private var entered = 0
        func hub() -> WindowsUserActivityHub {
            WindowsUserActivityHub(agentTag: 17, install: { [self] _, ctx in
                lock.withLock {
                    contexts.append(ctx)
                    return UnsafeMutableRawPointer(bitPattern: contexts.count)
                }
            }, live: { _ in true }, retire: { _ in })
        }
        func context(_ index: Int) -> WindowsUserActivityHub.Context { lock.withLock { contexts[index] } }
        var installations: Int { lock.withLock { contexts.count } }
        func enterMetadata() { lock.withLock { entered += 1 } }
        var metadataReads: Int { lock.withLock { entered } }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [-1, 2, 3, 4])
    func revokedAdmissionBetweenEnqueueAndWorkerEntryPreventsNativeRead(_ event: Int) async throws {
        let native = FakeNative(), hub = native.hub(), gate = WindowsTrainingAdmission()
        defer { gate.close() }
        let oldTicket = try #require(gate.beginReal(.task))
        let old = try hub.beginActionLease {
            guard gate.acceptsRealWork(oldTicket) else { throw CancellationError() }
        }
        let fence = old.readFence()
        #expect(fence())
        // Real lane checks its continuation ticket; the held fake worker then
        // enters the actual read body after physical/session revocation.
        let workers = AsyncStream<WindowsSnapshotReadLane.Job>.makeStream()
        defer { workers.continuation.finish() }
        let lane = WindowsSnapshotReadLane(runtime: .init(now: { DispatchTime(uptimeNanoseconds: 0) },
            arm: { _, _ in }, enqueue: { workers.continuation.yield($0) }))
        let pending = Task {
            try await lane.read { [fence] in
                guard fence() else { throw CancellationError() }
                native.enterMetadata()
                return 71
            }
        }
        defer { pending.cancel() }
        var jobs = workers.stream.makeAsyncIterator()
        let worker = try #require(await jobs.next())
        if event == -1 {
            gate.setSessionAvailable(false); gate.setSessionAvailable(true)
            // Same synthetic identity/successor is ready; old boundary stays retired.
        } else {
            hub.deliver(context: native.context(0), kind: event, x: 0, y: 0, timestampMs: 100)
        }
        #expect(!fence())
        worker()
        await #expect(throws: CancellationError.self) { _ = try await pending.value }
        #expect(native.metadataReads == 0)
        gate.finishReal(oldTicket)
        let freshTicket = try #require(gate.beginReal(.task))
        let fresh = try hub.beginActionLease {
            guard gate.acceptsRealWork(freshTicket) else { throw CancellationError() }
        }
        #expect(fresh.readFence()())
        #expect(!fence())
        gate.finishReal(freshTicket)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancelledCallerReleasesOriginalLeaseWhileNativeReadStillOccupiesLane() async throws {
        let native = FakeNative(), hub = native.hub()
        var lease: WindowsInputActionLease? = try hub.beginActionLease(verifyBoundary: {})
        weak let retainedLease = lease
        let fence = try #require(lease).readFence()
        #expect(fence() && native.installations == 1)
        let entered = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        let lane = WindowsSnapshotReadLane()
        defer { release.signal(); entered.continuation.finish() }
        let pending = Task {
            try await lane.read(within: .seconds(45)) { [fence] in
                guard fence() else { throw CancellationError() }
                native.enterMetadata()
                entered.continuation.yield(())
                // The native mock deliberately ignores Swift cancellation,
                // but an upper bound prevents a hung fixture on failure.
                _ = release.wait(timeout: .now() + .seconds(30))
                return 71
            }
        }
        defer { pending.cancel() }
        var enteredIterator = entered.stream.makeAsyncIterator()
        try #require(await enteredIterator.next() != nil)
        pending.cancel()
        await #expect(throws: CancellationError.self) { _ = try await pending.value }
        lease = nil
        #expect(retainedLease == nil)
        #expect(!fence())
        let fresh = try hub.beginActionLease(verifyBoundary: {})
        #expect(native.installations == 2)
        #expect(fresh.readFence()())
        #expect(!fence())
        await #expect(throws: WindowsSnapshotReadLane.Failure.occupied) {
            _ = try await lane.read { native.enterMetadata(); return 2 }
        }
        #expect(native.metadataReads == 1)
        // The defer releases the fake native worker; its abandoned result
        // cannot become a receipt for the cancelled caller or successor.
    }
}
