import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Actual listening gates the pill, screen observation and provider warm-up")
struct ListeningReadinessTests {
    @Test("A pending voice opener publishes no listening and starts no warm-up")
    func readyBeforeListening() async {
        let latch = LoopLatch()
        let router = FakeTurnRouter { _, _ in .ignore }
        let harness = LoopTestHarness(router: router, voice: FakeVoiceIO(opening: { await latch.enterAndWait() }))
        let opening = Task { await harness.coordinator.beginListening() }
        #expect(await latch.waitUntilEntered())
        #expect(await harness.coordinator.state == .idle)
        #expect(await harness.coordinator.isStartingOrListening)
        #expect(await harness.overlay.states.allSatisfy { $0.0 != .listening })
        #expect(await router.warmUpCount == 0)
        #expect(await harness.observer.beginCount == 0)
        #expect(await harness.observer.currentCount == 0)
        await latch.open()
        await opening.value
        #expect(await harness.coordinator.state == .listening)
        #expect(await waitUntil { await router.warmUpCount == 1 })
        await harness.coordinator.stop()
    }

    @Test("Failure before capture does not warm up and offers typing without provider details")
    func startupFailure() async {
        let router = FakeTurnRouter { _, _ in .ignore }
        let harness = LoopTestHarness(router: router, voice: FakeVoiceIO(opening: {
            throw LumiereError.providerUnavailable("sensitive-placeholder")
        }))
        await harness.coordinator.beginListening()
        #expect(await harness.coordinator.state == .error)
        #expect(await harness.overlay.states.last?.1 == runtimeExpected(.noVoice, legacy: SessionCoordinator.voiceUnavailableMessage))
        #expect(await harness.overlay.states.allSatisfy { $0.0 != .listening })
        #expect(await harness.observer.beginCount == 0)
        #expect(await router.warmUpCount == 0)
        await harness.coordinator.stop()
    }

    @Test("Shutdown fences a late microphone open and never restarts observation")
    func stoppedWhileStarting() async {
        let latch = LoopLatch()
        let router = FakeTurnRouter { _, _ in .ignore }
        let harness = LoopTestHarness(router: router, voice: FakeVoiceIO(opening: { await latch.enterAndWait() }))
        let opening = Task { await harness.coordinator.beginListening() }
        #expect(await latch.waitUntilEntered())
        await harness.coordinator.stop()
        await latch.open()
        await opening.value
        #expect(await harness.coordinator.state == .idle)
        #expect(await harness.overlay.states.allSatisfy { $0.0 != .listening })
        #expect(await router.warmUpCount == 0)
        #expect(await harness.observer.beginCount == 0)
    }

    @Test("A typed question does not opt in to an open microphone")
    func typedFollowUpRemainsText() async {
        let question = "Que data preferes?"
        let harness = LoopTestHarness(router: FakeTurnRouter { _, _ in
            .planner(stream: makePlannedStream([.control(.ask(question))]))
        })
        var typed = LoopTestFixtures.transcript("procura a data")
        typed.providerID = FastPathEngine.typedProviderID
        typed.origin = .typed
        await harness.coordinator.runTurn(transcript: typed)
        #expect(await harness.coordinator.state == .idle)
        #expect(await harness.voice.startListeningCount == 0)
        #expect(await harness.overlay.states.contains { $0.1 == question })
        await harness.coordinator.stop()
    }

    @Test("A failed follow-up opener keeps the actual question and does not display listening")
    func failedFollowUpOffersText() async {
        let question = "Em que cidade?"
        let harness = LoopTestHarness(router: FakeTurnRouter { _, _ in
            .planner(stream: makePlannedStream([.control(.ask(question))]))
        }, voice: FakeVoiceIO(opening: { throw LumiereError.providerUnavailable("sensitive-placeholder") }))
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("procura um hotel"))
        #expect(await harness.overlay.states.allSatisfy { $0.0 != .listening })
        #expect(await harness.coordinator.state == .error)
        #expect(await harness.overlay.states.last?.1?.contains(question) == true)
        #expect(await harness.overlay.states.last?.1?.contains("sensitive-placeholder") == false)
        await harness.coordinator.stop()
    }
}
