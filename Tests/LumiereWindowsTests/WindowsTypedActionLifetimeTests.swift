import Foundation
import Dispatch
import Testing
@testable import LumiereWindows

@Suite("Window-bound typed receipt physical lifetime (no UIA providers)")
struct WindowsTypedActionLifetimeTests {
    private final class FakeNative: @unchecked Sendable {
        private let lock = NSLock()
        private var contexts: [WindowsUserActivityHub.Context] = []
        private var nativeReads = 0
        func hub() -> WindowsUserActivityHub {
            WindowsUserActivityHub(agentTag: 17, install: { [self] _, ctx in
                lock.withLock {
                    contexts.append(ctx)
                    return UnsafeMutableRawPointer(bitPattern: contexts.count)
                }
            }, live: { _ in true }, retire: { _ in })
        }
        var installations: Int { lock.withLock { contexts.count } }
        func context(_ index: Int) -> WindowsUserActivityHub.Context { lock.withLock { contexts[index] } }
        func read() { lock.withLock { nativeReads += 1 } }
        var reads: Int { lock.withLock { nativeReads } }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [2, 3, 4])
    func revokedPhysicalRevisionRejectsWorkerEntryAndMutationCallback(_ kind: Int) async throws {
        let native = FakeNative(), hub = native.hub()
        let lifetime = WindowsTypedActionLifetime(lease: try hub.beginActionLease(verifyBoundary: {}))
        let fence = lifetime.fence()
        let jobs = AsyncStream<WindowsSnapshotReadLane.Job>.makeStream()
        defer { jobs.continuation.finish(); lifetime.revoke() }
        let lane = WindowsSnapshotReadLane(runtime: .init(now: { DispatchTime(uptimeNanoseconds: 0) },
                 arm: { _, _ in }, enqueue: { jobs.continuation.yield($0) }))
        let task = Task {
            try await lifetime.run {
                try await lane.read {
                    guard fence() else { throw CancellationError() }
                    native.read()
                    return 17
                }
            }
        }
        defer { task.cancel() }
        var worker = jobs.stream.makeAsyncIterator()
        let queued = try #require(await worker.next())
        // Synchronous hook event, while the actual Swift monitor is not involved.
        hub.deliver(context: native.context(0), kind: kind, x: 0, y: 0, timestampMs: 100)
        queued()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(native.reads == 0)
        #expect(!fence()) // same old callback cannot authorize a mutation
        let fresh = WindowsTypedActionLifetime(lease: try hub.beginActionLease(verifyBoundary: {}))
        #expect(native.installations == 2)
        #expect(fresh.fence()())
        #expect(!fence())
        fresh.revoke()
    }

    @Test(.timeLimit(.minutes(1)))
    func cancelWhileNativeCallIsBlockedReleasesOriginalDemandBeforeReturn() async throws {
        let native = FakeNative(), hub = native.hub()
        let old = WindowsTypedActionLifetime(lease: try hub.beginActionLease(verifyBoundary: {}))
        let fence = old.fence()
        let entered = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal(); entered.continuation.finish(); old.revoke() }
        // A synchronous native provider can remain blocked even on a cancelled task.
        @Sendable func nativeWait() { _ = release.wait(timeout: .now() + .seconds(30)) }
        let task = Task.detached {
            try await old.run {
                guard fence() else { throw CancellationError() }
                native.read()
                entered.continuation.yield(())
                nativeWait()
                return fence() // a late success cannot authorize new work
            }
        }
        defer { task.cancel() }
        var start = entered.stream.makeAsyncIterator()
        try #require(await start.next() != nil)
        #expect(fence())
        task.cancel()
        #expect(!fence())
        // No release of the native semaphore, no await on the blocked task:
        // the old scope is retained but its watcher demand must already be gone.
        let fresh = WindowsTypedActionLifetime(lease: try hub.beginActionLease(verifyBoundary: {}))
        defer { fresh.revoke() }
        #expect(native.installations == 2)
        #expect(fresh.fence()())
        #expect(!fence())
        release.signal()
        #expect(try await task.value == false)
        #expect(native.reads == 1)
    }

    @Test(arguments: [2, 3, 4])
    func boundedMediaStepsDoNotAcquireANewRevisionAfterFirstConfirmedStep(_ kind: Int) throws {
        let native = FakeNative(), hub = native.hub()
        let original = WindowsTypedActionLifetime(lease: try hub.beginActionLease(verifyBoundary: {}))
        let fence = original.fence()
        #expect(fence()) // original media read
        #expect(fence()) // first checked increment
        native.read()    // synthetic accepted/confirmed receipt
        #expect(fence()) // first readback
        hub.deliver(context: native.context(0), kind: kind, x: 0, y: 0, timestampMs: 120)
        // Next bounded increment would be forbidden even if its own target,
        // retained element generation and numeric range were still identical.
        #expect(!fence())
        if fence() { native.read() }
        #expect(native.reads == 1)
        let next = WindowsTypedActionLifetime(lease: try hub.beginActionLease(verifyBoundary: {}))
        #expect(native.installations == 2)
        #expect(next.fence()())
        #expect(!fence())
        next.revoke()
    }

    @Test(.timeLimit(.minutes(1)))
    func oldBoundaryCannotAuthorizeSuccessorEvenWithSamePhysicalWindow() async throws {
        let native = FakeNative(), hub = native.hub(), gate = WindowsTrainingAdmission()
        defer { gate.close() }
        let ticket = try #require(gate.beginReal(.task))
        let old = WindowsTypedActionLifetime(lease: try hub.beginActionLease {
            guard gate.acceptsRealWork(ticket) else { throw CancellationError() }
        })
        let fence = old.fence()
        #expect(fence())
        gate.setSessionAvailable(false); gate.setSessionAvailable(true)
        #expect(!fence())
        gate.finishReal(ticket)
        let next = try #require(gate.beginReal(.task))
        let fresh = WindowsTypedActionLifetime(lease: try hub.beginActionLease {
            guard gate.acceptsRealWork(next) else { throw CancellationError() }
        })
        #expect(fresh.fence()())
        #expect(!fence())
        gate.finishReal(next)
    }
}
