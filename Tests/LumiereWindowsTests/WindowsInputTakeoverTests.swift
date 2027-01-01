import Foundation
import Testing
import LumierePlatform
@testable import LumiereWindows

/// Synthetic backend: no desktop, hook installation or input injection.
@Suite("Windows physical takeover and watcher handover")
struct WindowsInputTakeoverTests {
    private final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        private var contexts: [WindowsUserActivityHub.Context] = []
        private var healthy = true

        func install(_ tag: UInt, _ ctx: WindowsUserActivityHub.Context) -> UnsafeMutableRawPointer? {
            lock.withLock {
                contexts.append(ctx)
                return UnsafeMutableRawPointer(bitPattern: contexts.count)
            }
        }
        func loseMonitor() { lock.withLock { healthy = false } }
        func live(_ handle: UnsafeMutableRawPointer) -> Bool { lock.withLock { healthy } }
        func context(_ index: Int) -> WindowsUserActivityHub.Context { lock.withLock { contexts[index] } }
        func makeHub() -> WindowsUserActivityHub {
            WindowsUserActivityHub(agentTag: 17, install: { self.install($0, $1) },
                live: { self.live($0) }, retire: { _ in })
        }
    }

    @Test(arguments: [2, 3, 4])
    func aPhysicalInputWithdrawsTheInFlightPrimitive(_ kind: Int) throws {
        let native = Fake(), hub = native.makeHub()
        let old = try hub.beginDispatch()
        defer { hub.endDispatch() }
        try hub.verify(old)
        hub.deliver(context: native.context(0), kind: kind, x: 1, y: 1, timestampMs: 100)
        #expect(throws: CancellationError.self) { try hub.verify(old) }
        // Another dispatch can never revive the first one.
        let fresh = try hub.beginDispatch()
        defer { hub.endDispatch() }
        try hub.verify(fresh)
        #expect(throws: CancellationError.self) { try hub.verify(old) }
    }

    @Test(arguments: [2, 3, 4])
    func oneShotLeaseAcrossPassivePrepareIsWithdrawnByPhysicalInput(_ kind: Int) throws {
        let native = Fake(), hub = native.makeHub()
        let old = try hub.beginActionLease(verifyBoundary: {})
        try old.verify()
        // The passive COM query was pending. A real user event is delivered
        // synchronously to the same watcher; do not rely on async observers.
        hub.deliver(context: native.context(0), kind: kind, x: 1, y: 1, timestampMs: 100)
        #expect(throws: CancellationError.self) { try old.verify() }
        let fresh = try hub.beginActionLease(verifyBoundary: {})
        try fresh.verify()
        #expect(throws: CancellationError.self) { try old.verify() }
    }

    @Test func oneShotLeaseCannotBorrowTheUnlockedSuccessorAdmission() throws {
        let native = Fake(), hub = native.makeHub(), gate = WindowsTrainingAdmission()
        defer { gate.close() }
        let oldTicket = try #require(gate.beginReal(.task))
        let old = try hub.beginActionLease {
            guard gate.acceptsRealWork(oldTicket) else { throw CancellationError() }
        }
        try old.verify()
        gate.setSessionAvailable(false); gate.setSessionAvailable(true)
        #expect(throws: CancellationError.self) { try old.verify() }
        let freshTicket = try #require(gate.beginReal(.task))
        let fresh = try hub.beginActionLease {
            guard gate.acceptsRealWork(freshTicket) else { throw CancellationError() }
        }
        try fresh.verify()
        #expect(throws: CancellationError.self) { try old.verify() }
        gate.finishReal(oldTicket)
        gate.finishReal(freshTicket)
    }

    @Test func aLateCallbackFromRetiredWatcherCannotWithdrawOrAuthorizeTheNewOne() throws {
        let native = Fake(), hub = native.makeHub()
        let old = try hub.beginDispatch()
        let retired = native.context(0)
        hub.endDispatch()
        let fresh = try hub.beginDispatch()
        defer { hub.endDispatch() }
        #expect(old.generation != fresh.generation)
        hub.deliver(context: retired, kind: 2, x: 0, y: 0, timestampMs: 101)
        #expect(throws: CancellationError.self) { try hub.verify(old) }
        try hub.verify(fresh)
        hub.deliver(context: native.context(1), kind: 3, x: 0, y: 0, timestampMs: 102)
        #expect(throws: CancellationError.self) { try hub.verify(fresh) }
    }

    @Test func aPhysicalKeyWhileWatchIsStartingCannotBeSwallowed() {
        let hub = WindowsUserActivityHub(agentTag: 17, install: { _, ctx in
            ctx.owner?.deliver(context: ctx, kind: 3, x: 0, y: 0, timestampMs: 99)
            return UnsafeMutableRawPointer(bitPattern: 1)
        }, live: { _ in true }, retire: { _ in })
        #expect(throws: CancellationError.self) { _ = try hub.beginDispatch() }
    }

    @Test func incompleteOrLostMonitorCannotAdmitAnInput() throws {
        let missing = WindowsUserActivityHub(agentTag: 7, install: { _, _ in nil },
            live: { _ in true }, retire: { _ in })
        #expect(throws: InputDispatchRefusal.hostUnavailable) { _ = try missing.beginDispatch() }
        let native = Fake(), hub = native.makeHub()
        let ticket = try hub.beginDispatch()
        defer { hub.endDispatch() }
        native.loseMonitor()
        #expect(throws: CancellationError.self) { try hub.verify(ticket) }
        #expect(throws: InputDispatchRefusal.hostUnavailable) { _ = try hub.beginDispatch() }
    }

    @Test func escapeAndMoveRetainTheirExistingHigherLevelPolicy() throws {
        let native = Fake(), hub = native.makeHub()
        let ticket = try hub.beginDispatch()
        defer { hub.endDispatch() }
        for kind in [0, 1, -1, 5] {
            hub.deliver(context: native.context(0), kind: kind, x: 0, y: 0, timestampMs: 103)
            try hub.verify(ticket)
        }
    }
}
