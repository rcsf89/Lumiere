import Foundation
import Testing
@testable import LumiereWindows

@Suite("An explicit desktop Stop fences queued text and voice only")
struct WindowsQueuedStopTests {
    private final class FactoryCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        var count: Int { lock.withLock { value } }
        func create() -> Int { lock.withLock { value += 1; return value } }
    }

    private func waitForParked(_ gate: WindowsTrainingAdmission) async -> Bool {
        for _ in 0..<200 {
            if gate.waitingActivationCount == 1 { return true }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return false
    }

    @Test(.timeLimit(.minutes(1))) func stopFinishesBeforeOldQueuedStartsWithNoAssembly() async throws {
        let gate = WindowsTrainingAdmission(), counter = FactoryCounter()
        defer { gate.close() }
        let slot = WindowsLazySessionSlot<Int> { counter.create() }
        let text = try #require(gate.beginReal(.task))
        let voice = try #require(gate.beginReal(.voice))
        let settings = try #require(gate.beginReal(.settings))
        let confirmation = try #require(gate.beginReal(.confirmation))
        let stop = try #require(gate.beginReal(.stop))
        #expect(await slot.existing() == nil)
        gate.finishReal(stop, voiceStopped: true)

        for stale in [text, voice] {
            #expect(!gate.acceptsRealWork(stale))
            #expect(await gate.waitForEarlierStops(stale) == false)
            let ticket = WindowsExplicitActivationTicket(epoch: 0) { _ in gate.acceptsRealWork(stale) }
            #expect(await slot.obtainForRealWork(admission: ticket) == nil)
            gate.finishReal(stale)
        }
        #expect(counter.count == 0)
        #expect(gate.acceptsRealWork(settings))
        #expect(gate.acceptsRealWork(confirmation))
        gate.finishReal(settings)
        gate.finishReal(confirmation)

        let fresh = try #require(gate.beginReal(.task))
        #expect(await gate.waitForEarlierStops(fresh))
        let ticket = WindowsExplicitActivationTicket(epoch: 0) { _ in gate.acceptsRealWork(fresh) }
        #expect(await slot.obtainForRealWork(admission: ticket) == 1)
        gate.finishReal(fresh)
    }

    @Test(.timeLimit(.minutes(1))) func laterStopInvalidatesWaitingStartAndNewVoiceWaitsForBothStops() async throws {
        let gate = WindowsTrainingAdmission()
        defer { gate.close() }
        let first = try #require(gate.beginReal(.stop))
        let stale = try #require(gate.beginReal(.voice))
        let staleWait = Task { await gate.waitForEarlierStops(stale) }
        #expect(await waitForParked(gate))
        #expect(!gate.acceptsRealWork(stale))

        let second = try #require(gate.beginReal(.stop))
        #expect(await staleWait.value == false)
        gate.finishReal(stale)
        let fresh = try #require(gate.beginReal(.voice))
        let freshWait = Task { await gate.waitForEarlierStops(fresh) }
        #expect(await waitForParked(gate))
        gate.finishReal(second, voiceStopped: true)
        #expect(gate.waitingActivationCount == 1)
        #expect(!gate.acceptsRealWork(fresh))
        gate.finishReal(first, voiceStopped: true)
        #expect(await freshWait.value)
        #expect(gate.acceptsRealWork(fresh))
        gate.finishReal(fresh)
        // Neither old Stop released the reservation belonging to fresh voice.
        #expect(gate.beginTrainingCheck() == .busy)
    }

    @Test(.timeLimit(.minutes(1))) func pendingActivationCanBeCancelledWithoutConsumingStop() async throws {
        let gate = WindowsTrainingAdmission()
        defer { gate.close() }
        let stop = try #require(gate.beginReal(.stop))
        let request = try #require(gate.beginReal(.task))
        let waiting = Task { await gate.waitForEarlierStops(request) }
        #expect(await waitForParked(gate))
        waiting.cancel()
        #expect(await waiting.value == false)
        #expect(gate.waitingActivationCount == 0)
        gate.finishReal(request)
        let next = try #require(gate.beginReal(.task))
        #expect(!gate.acceptsRealWork(next))
        gate.finishReal(stop)
        #expect(await gate.waitForEarlierStops(next))
        gate.finishReal(next)
    }

    @Test(.timeLimit(.minutes(1))) func cancellingDuplicateWaitDoesNotCancelOriginalWaiter() async throws {
        let gate = WindowsTrainingAdmission()
        defer { gate.close() }
        let stop = try #require(gate.beginReal(.stop))
        let request = try #require(gate.beginReal(.task))
        let original = Task { await gate.waitForEarlierStops(request) }
        #expect(await waitForParked(gate))
        let duplicate = Task { await gate.waitForEarlierStops(request) }
        duplicate.cancel()
        #expect(await duplicate.value == false)
        #expect(gate.waitingActivationCount == 1)
        gate.finishReal(stop)
        #expect(await original.value)
        gate.finishReal(request)
    }

    @Test("An admitted request not yet parked cannot revive after lock/unlock")
    func unlockDoesNotReadmitOldRealWork() async throws {
        let gate = WindowsTrainingAdmission()
        defer { gate.close() }
        let operations: [WindowsTrainingAdmission.RealOperation] = [.task, .voice, .settings, .confirmation]
        let old = try operations.map { op in
            try #require(gate.beginReal(op))
        }
        gate.setSessionAvailable(false); gate.setSessionAvailable(true)
        for ticket in old {
            #expect(!gate.acceptsRealWork(ticket))
            if ticket == old[0] || ticket == old[1] {
                #expect(await gate.waitForEarlierStops(ticket) == false)
            }
            gate.finishReal(ticket)
        }
        let fresh = try #require(gate.beginReal(.task))
        #expect(gate.acceptsRealWork(fresh))
        gate.finishReal(fresh)
    }

    @Test(.timeLimit(.minutes(1))) func availabilityLossAndCloseReleasePendingWaiters() async throws {
        for closing in [false, true] {
            let gate = WindowsTrainingAdmission()
            defer { gate.close() }
            let stop = try #require(gate.beginReal(.stop))
            let request = try #require(gate.beginReal(.task))
            let waiting = Task { await gate.waitForEarlierStops(request) }
            #expect(await waitForParked(gate))
            if closing { gate.close() } else { gate.setSessionAvailable(false) }
            #expect(await waiting.value == false)
            #expect(gate.waitingActivationCount == 0)
            gate.finishReal(request)
            if !closing {
                let lockedStop = try #require(gate.beginReal(.stop))
                #expect(await gate.waitForEarlierStops(lockedStop))
                gate.finishReal(lockedStop, voiceStopped: true)
            }
            gate.finishReal(stop, voiceStopped: true)
        }
    }
}
