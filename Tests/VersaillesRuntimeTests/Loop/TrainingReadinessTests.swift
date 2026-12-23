import Foundation
import Testing
import VersaillesCore
@testable import VersaillesRuntime

@Suite("Training readiness reads real-session state without acting")
struct TrainingReadinessTests {
    @Test("The coordinator is not eligible while the real plan is still in progress")
    func realSessionBusy() async {
        let latch = LoopLatch()
        let router = FakeTurnRouter { _, _ in
            await latch.enterAndWait()
            return .ignore
        }
        let harness = LoopTestHarness(router: router)
        #expect(await harness.coordinator.isIdleForTraining)
        var typed = LoopTestFixtures.transcript("abre Notas")
        typed.origin = .typed
        typed.providerID = FastPathEngine.typedProviderID
        let request = typed
        let turn = Task { await harness.coordinator.runTurn(transcript: request) }
        let entered = await latch.waitUntilEntered()
        #expect(entered)
        if entered {
            #expect(!(await harness.coordinator.isIdleForTraining))
            #expect(await harness.executor.executedSteps.isEmpty)
        }
        await latch.open()
        await turn.value
        #expect(await harness.coordinator.isIdleForTraining)
        await harness.coordinator.stop()
    }

    @Test("Preparing and then opening a microphone are both ineligible")
    func voiceIsNeverIdleForTraining() async {
        let latch = LoopLatch()
        let router = FakeTurnRouter { _, _ in .ignore }
        let voice = FakeVoiceIO(opening: { await latch.enterAndWait() })
        let harness = LoopTestHarness(router: router, voice: voice)
        let opening = Task { await harness.coordinator.beginListening() }
        let entered = await latch.waitUntilEntered()
        #expect(entered)
        if entered {
            #expect(await harness.coordinator.state == .idle)
            #expect(!(await harness.coordinator.isIdleForTraining))
        }
        await latch.open()
        await opening.value
        #expect(await harness.coordinator.state == .listening)
        #expect(!(await harness.coordinator.isIdleForTraining))
        await harness.coordinator.stop()
    }
}
