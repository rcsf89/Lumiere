import Foundation
import Testing
@testable import LumiereWindows

@Suite("Desktop activation tickets cannot inherit a later unlocked epoch")
struct WindowsExplicitActivationTicketTests {
    private final class EpochMirror: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 0

        var epoch: UInt64 { lock.withLock { value } }
        func fence() { lock.withLock { value &+= 1 } }
        func matches(_ expected: UInt64) -> Bool { lock.withLock { value == expected } }
    }

    private final class FactoryCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        var count: Int { lock.withLock { value } }
        func create() -> Int { lock.withLock { value += 1; return value } }
    }

    @Test func staleQueuedAdmissionCannotOpenOrBorrowTheLazyResource() async throws {
        for operation in [WindowsTrainingAdmission.RealOperation.task, .voice, .settings, .confirmation] {
            let mirror = EpochMirror(), gate = WindowsTrainingAdmission(), counter = FactoryCounter()
            let slot = WindowsLazySessionSlot<Int> { counter.create() }
            let old = try #require(gate.beginReal(operation))
            let stale = WindowsExplicitActivationTicket(epoch: mirror.epoch) { expected in
                gate.acceptsRealWork(old) && mirror.matches(expected)
            }
            #expect(stale.isCurrent)

            // Simulate the actor entry being delayed until after lock/resume.
            gate.setSessionAvailable(false)
            mirror.fence()
            #expect(!stale.isCurrent)
            gate.setSessionAvailable(true)
            // Availability alone is insufficient: the desktop lifetime
            // and the independent mirror epoch now both retain the fence.
            #expect(!gate.acceptsRealWork(old))
            #expect(!stale.isCurrent)
            #expect(await slot.obtainForRealWork(admission: stale) == nil)
            #expect(counter.count == 0)
            gate.finishReal(old)

            let fresh = try #require(gate.beginReal(operation))
            let admitted = WindowsExplicitActivationTicket(epoch: mirror.epoch) { expected in
                gate.acceptsRealWork(fresh) && mirror.matches(expected)
            }
            #expect(admitted.isCurrent)
            #expect(await slot.obtainForRealWork(admission: admitted) == 1)
            #expect(await slot.obtainForRealWork(admission: stale) == nil)
            #expect(counter.count == 1)
            gate.finishReal(fresh)
        }
    }

    @Test func closedGateRejectsPreviouslyAdmittedWorkBeforeSlotCloses() async throws {
        let gate = WindowsTrainingAdmission(), counter = FactoryCounter()
        let slot = WindowsLazySessionSlot<Int> { counter.create() }
        let real = try #require(gate.beginReal(.task))
        let admitted = WindowsExplicitActivationTicket(epoch: 0) { _ in gate.acceptsRealWork(real) }
        #expect(admitted.isCurrent)
        gate.close()
        #expect(!admitted.isCurrent)
        #expect(await slot.obtainForRealWork(admission: admitted) == nil)
        #expect(counter.count == 0)
        gate.finishReal(real)
    }

    @Test func explicitStopCanStillInspectWithoutBuildingWhileUnavailable() async throws {
        let gate = WindowsTrainingAdmission(), counter = FactoryCounter()
        let slot = WindowsLazySessionSlot<Int> { counter.create() }
        gate.setSessionAvailable(false)
        let stop = try #require(gate.beginReal(.stop))
        #expect(await slot.existing() == nil)
        gate.finishReal(stop, voiceStopped: true)
        #expect(counter.count == 0)
    }
}
