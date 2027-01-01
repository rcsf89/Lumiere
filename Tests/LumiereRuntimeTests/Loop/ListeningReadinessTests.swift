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

    #if os(Windows)
    @Test func startupVoiceDiagnosticsAreLocalizedAndOpaque() async {
        for reason in VoiceInputFailureReason.allCases {
            #expect(Set(InterfaceLanguage.allCases.map { reason.interfaceMessage(language: $0) }).count == 7)
            #expect(VoiceInputFailureReason.recognize(reason.error) == reason)
        }
        let secret = "C:\\private\\model secret"
        #expect(VoiceInputFailureReason.recognize(LumiereError.providerUnavailable("voice-input:" + secret)) == nil)
        for language in InterfaceLanguage.allCases {
            for reason in [VoiceInputFailureReason.engineMissing, .modelUnavailable, .microphoneUnavailable, .microphoneDenied] {
                let router = FakeTurnRouter { _, _ in .ignore }
                let harness = LoopTestHarness(router: router, voice: FakeVoiceIO(opening: {
                    throw reason.error
                }), currentDisplayLanguage: { language })
                await harness.coordinator.beginListening()
                #expect(await harness.coordinator.state == .error)
                #expect(await harness.overlay.states.last?.1 == reason.interfaceMessage(language: language))
                #expect(await harness.overlay.states.allSatisfy { $0.0 != .listening })
                #expect(await router.warmUpCount == 0)
                await harness.coordinator.stop()
            }
            let harness = LoopTestHarness(router: FakeTurnRouter { _, _ in .ignore }, voice: FakeVoiceIO(opening: {
                throw LumiereError.providerUnavailable(secret)
            }), currentDisplayLanguage: { language })
            await harness.coordinator.beginListening()
            #expect(await harness.overlay.states.last?.1 == runtimeExpected(.noVoice, legacy: SessionCoordinator.voiceUnavailableMessage, language: language))
            #expect(await harness.overlay.states.last?.1?.contains(secret) == false)
            await harness.coordinator.stop()
        }
    }
    #endif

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
