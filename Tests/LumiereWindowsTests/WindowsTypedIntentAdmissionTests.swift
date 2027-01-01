import Foundation
import Testing
@testable import LumiereWindows

@Suite("R11 typed activation order before the actor")
struct WindowsTypedIntentAdmissionTests {
    @Test func newerTypedCorrectionSupersedesEarlierSetupButNotIndependentSettings() throws {
        let gate = WindowsTrainingAdmission()
        let older = try #require(gate.beginReal(.task))
        let settings = try #require(gate.beginReal(.settings))
        let fresh = try #require(gate.beginReal(.task))
        #expect(!gate.acceptsRealWork(older))
        #expect(gate.acceptsRealWork(fresh))
        #expect(gate.acceptsRealWork(settings))
        gate.finishReal(fresh)
        #expect(!gate.acceptsRealWork(older)) // no rewind when newer finishes
        gate.finishReal(older); gate.finishReal(settings)
    }

    @Test(.timeLimit(.minutes(1))) func staleTextWaitingBehindEarlierStopCannotResume() async throws {
        let gate = WindowsTrainingAdmission()
        let stop = try #require(gate.beginReal(.stop))
        let older = try #require(gate.beginReal(.task))
        let parked = Task { await gate.waitForEarlierStops(older) }
        defer { parked.cancel(); gate.close() }
        // Wait for either explicit enrollment or cancellation, not a guessed sleep.
        // A finite iteration guard prevents a hanging test if the backend regresses.
        var admitted = false
        for _ in 0..<20_000 {
            if gate.waitingActivationCount == 1 { admitted = true; break }
            await Task.yield()
        }
        #expect(admitted)
        let fresh = try #require(gate.beginReal(.task))
        #expect(gate.waitingActivationCount == 0)
        gate.finishReal(stop, voiceStopped: true)
        #expect(!(await parked.value))
        #expect(await gate.waitForEarlierStops(fresh))
        #expect(gate.acceptsRealWork(fresh) && !gate.acceptsRealWork(older))
        gate.finishReal(older); gate.finishReal(fresh)
    }

    @Test func newerTextOrVoiceRevokesOlderVoiceStartupButKeepsConservativeReservation() throws {
        let gate = WindowsTrainingAdmission()
        let old = try #require(gate.beginReal(.voice))
        let typed = try #require(gate.beginReal(.task))
        #expect(!gate.acceptsRealWork(old) && gate.acceptsRealWork(typed))
        let fresh = try #require(gate.beginReal(.voice))
        #expect(!gate.acceptsRealWork(old) && !gate.acceptsRealWork(typed))
        #expect(gate.acceptsRealWork(fresh))
        gate.finishReal(old); gate.finishReal(typed); gate.finishReal(fresh)
        #expect(gate.beginTrainingCheck() == .busy)
    }

    @Test func explicitVoiceGestureRevokesOlderQueuedTextWithoutChangingConfirmationRules() throws {
        let gate = WindowsTrainingAdmission()
        let older = try #require(gate.beginReal(.task))
        let voice = try #require(gate.beginReal(.voice))
        let confirmation = try #require(gate.beginReal(.confirmation))
        #expect(!gate.acceptsRealWork(older))
        #expect(gate.acceptsRealWork(voice))
        #expect(gate.acceptsRealWork(confirmation))
        gate.finishReal(older); gate.finishReal(voice); gate.finishReal(confirmation)
        // Reservation is still conservative, as expected until physical Stop.
        #expect(gate.beginTrainingCheck() == .busy)
    }
}
