import Foundation
import Dispatch
import Testing
import LumiereCore
@testable import LumiereWindows

/// These tests exercise only the synchronous lane, the original numeric/opaque
/// gate receipts and synthetic DPI classifications. They do not call Win32,
/// COM, a desktop, input, model, or image codec.
@Suite("R12 scoped render lifetime")
struct WindowsScopedRenderLaneTests {
    private final class Tick: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 10
        func now() -> DispatchTime { lock.withLock { DispatchTime(uptimeNanoseconds:value) } }
        func expire() { lock.withLock { value = 2_000_000_010 } }
    }

    private final class WorkerAudit: @unchecked Sendable {
        private let lock = NSLock()
        private var late = false, watchdog = false
        func markLate() { lock.withLock { late = true } }
        func markWatchdog() { lock.withLock { watchdog = true } }
        var clean: Bool { lock.withLock { !late && !watchdog } }
    }

    @Test func aWorkerPermitCannotOutliveItsSynchronousJob() async throws {
        let lane = WindowsSnapshotReadLane()
        let permit = try await lane.readFenced { permit in
            try permit.verify()
            return permit // adversarial fixture; never keep this in production
        }
        #expect(throws: CancellationError.self) { try permit.verify() }
        #expect(try await lane.read { 42 } == 42) // unchanged ordinary lane
        #expect(throws: CancellationError.self) { try permit.verify() }
    }

    @Test func aClockExpiredWorkerRefusesItsNextStageEvenBeforeTimerDelivery() async throws {
        let clock = Tick()
        let lane = WindowsSnapshotReadLane(runtime: .init(now: { clock.now() }, arm: { _,_ in }, enqueue: { $0() }))
        await #expect(throws: WindowsSnapshotReadLane.Failure.deadline) {
            _ = try await lane.readFenced { permit in
                try permit.verify()
                clock.expire() // The injected independent timeout callback has not fired.
                try permit.verify()
                Issue.record("An elapsed worker permit entered a sensitive stage")
                return 99
            }
        }
        #expect(try await lane.read { 71 } == 71)
    }

    @Test(.timeLimit(.minutes(1))) func actualDispatchLaneRetainsSlotWhileCancelledCallerReturns() async throws {
        let lane = WindowsSnapshotReadLane(runtime: .live(label: "lumiere.tests.scoped-render-held"))
        let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let exited = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let hold = DispatchSemaphore(value: 0), audit = WorkerAudit()
        defer { hold.signal(); entered.continuation.finish(); exited.continuation.finish() }
        let pending = Task {
            try await lane.readFenced(within: .seconds(30)) { permit in
                try permit.verify()
                defer { exited.continuation.yield(()); exited.continuation.finish() }
                entered.continuation.yield(()); entered.continuation.finish()
                if hold.wait(timeout: .now()+10) != .success {
                    audit.markWatchdog()
                }
                try permit.verify()
                audit.markLate()
                return 71
            }
        }
        defer { pending.cancel() }
        var entry = entered.stream.makeAsyncIterator()
        try #require(await entry.next() != nil)
        pending.cancel()
        await #expect(throws: CancellationError.self) { _ = try await pending.value }
        await #expect(throws: WindowsSnapshotReadLane.Failure.occupied) { _ = try await lane.read { 42 } }
        hold.signal()
        var exit = exited.stream.makeAsyncIterator()
        try #require(await exit.next() != nil)
        #expect(audit.clean)
    }

    @Test func publicGenerationReuseNeverRenewsAnInflightRenderAdmission() throws {
        let gate = WindowsCaptureGate()
        #expect(throws: LumiereError.self) { _ = try gate.renderAdmission() }
        gate.open(9)
        let old = try gate.renderAdmission()
        try gate.check(old)
        gate.invalidate();gate.open(9)
        #expect(try gate.ticket() == old.version) // deliberate coincidental reuse of a public number
        #expect(throws: LumiereError.self) { try gate.check(old) }
        let fresh = try gate.renderAdmission();try gate.check(fresh)
        gate.suspend();gate.resume()
        #expect(throws: LumiereError.self) { try gate.check(fresh) }
        try gate.check(try gate.renderAdmission())
    }

    @Test func exactPerMonitorModeRetainsOsClassNotRawHandleBits() {
        let contexts: [(Int?, WindowsCaptureDpiPolicy.Mode?)] = [
            (nil,nil),(0,nil),(1,nil),(2,.perMonitor),(3,.perMonitorV2), (0x102,.perMonitor),(0x103,.perMonitorV2)
        ]
        for (context, expected) in contexts {
            #expect(WindowsCaptureDpiPolicy.mode(context, isPerMonitor: { $0 == 2 || $0 == 0x102 },
                isPerMonitorV2: { $0 == 3 || $0 == 0x103 }) == expected)
        }
    }
}
