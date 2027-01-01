import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime

/// Native ticket order is the gesture order, not the order asynchronously
/// re-entering the coordinator after lazy session setup.
@Suite("R11 explicit native input order")
struct R11NativeInputOrderTests {
    private func typed(_ text: String) -> Transcript {
        var request = LoopTestFixtures.transcript(text)
        request.origin = .typed
        return request
    }

    @Test func delayedOlderTypedAndDuplicateCannotRouteOrActAfterCorrection() async {
        let wrong = LoopTestFixtures.step(.openApplication(name: "Mail"), origin: .fastPath)
        let right = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let correction = typed("abre o Notas")
        let older = typed("abre o Mail")
        let router = FakeTurnRouter { transcript, _ in
            .local(steps: [transcript.text == correction.text ? right : wrong])
        }
        let h = LoopTestHarness(router: router)
        let c = h.coordinator
        // Newer native activation reached the actor first.
        await c.runTurn(transcript: correction, objectiveAdmission: 102)
        await c.runTurn(transcript: older, objectiveAdmission: 101)
        await c.runTurn(transcript: correction, objectiveAdmission: 102)
        #expect(await router.routedTranscripts.map(\.text) == [correction.text])
        #expect(await h.executor.executedSteps.map(\.id) == [right.id])
        #expect(h.overlay.objective.events.filter { $0.0 == .began }.map { $0.2 } == [102])
        await c.stop()
    }

    @Test func oldVoiceOpeningAndOldWrittenRequestCannotStealNewerAdmission() async throws {
        let action = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .local(steps: [action]) }
        let h = LoopTestHarness(router: router)
        let c = h.coordinator
        let correction = typed("abre o Notas")
        await c.runTurn(transcript: correction, objectiveAdmission: 202)
        // The asynchronous callback for a voice gesture before the correction
        // must not reopen capture. A fresh voice ticket is a different request.
        await c.beginListening(objectiveAdmission: 201)
        #expect(await h.voice.captureID == nil)
        await c.beginListening(objectiveAdmission: 203)
        let fresh = try #require(await h.voice.captureID)
        await c.runTurn(transcript: typed("abre o Mail"), objectiveAdmission: 202)
        await c.runTurn(transcript: typed("abre o Mail"), objectiveAdmission: 201)
        #expect(await h.voice.captureID == fresh)
        var spoken = LoopTestFixtures.transcript("abre o Notas")
        spoken.origin = .shortcut
        spoken.localVoiceCaptureID = fresh
        await c.handleVoiceEvent(.transcript(spoken))
        #expect(await waitUntil { await h.executor.executedSteps.count == 2 })
        #expect(await router.routedTranscripts.map(\.origin) == [.typed, .shortcut])
        #expect(h.overlay.objective.events.filter { $0.0 == .began }.map { $0.2 } == [202, 203])
        await c.stop()
    }

    @Test func delayedToggleCannotInterruptNewCaptureAndOnlyFreshToggleCanStop() async {
        let h = LoopTestHarness(router: FakeTurnRouter { _, _ in .ignore })
        let c = h.coordinator
        await c.beginListening(objectiveAdmission: 405)
        #expect(await c.state == .listening)
        let count = await h.voice.stopListeningCount
        await c.interruptListeningForNativeGesture(objectiveAdmission: 404)
        await c.interruptListeningForNativeGesture(objectiveAdmission: 406, explicitInputCurrent: { false })
        #expect(await c.state == .listening)
        #expect(await h.voice.stopListeningCount == count)
        await c.interruptListeningForNativeGesture(objectiveAdmission: 407, explicitInputCurrent: { true })
        #expect(await c.state != .listening)
        #expect(await h.voice.stopListeningCount > count)
        await c.stop()
    }

    @Test func supersededVoiceStartupNeverPublishesListeningOrConsumesLateFinal() async throws {
        let opening = LoopLatch()
        let current = SessionActivityFlag()
        let voice = FakeVoiceIO(opening: { await opening.enterAndWait() })
        let router = FakeTurnRouter { _, _ in .ignore }
        let h = LoopTestHarness(router: router, voice: voice)
        let c = h.coordinator
        let pending = Task { await c.beginListening(replyAdmission: 510, explicitInputCurrent: { current.value }) }
        #expect(await opening.waitUntilEntered())
        current.value = false
        await opening.open()
        await pending.value
        #expect(await c.state != .listening)
        #expect(await voice.stopListeningCount > 0)
        var stale = LoopTestFixtures.transcript("abre uma aplicação")
        stale.origin = .shortcut
        let retiredCapture = try #require(await voice.captureID)
        stale.localVoiceCaptureID = retiredCapture
        await c.handleVoiceEvent(.transcript(stale))
        #expect(await router.routedTranscripts.isEmpty)
        await c.stop()
    }

    @Test func invalidatedFinalAtLastNativeHopCannotClaimOrAct() async {
        let action = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .local(steps: [action]) }
        let h = LoopTestHarness(router: router)
        let c = h.coordinator
        let current = SessionActivityFlag(false)
        await c.runTurn(transcript: typed("abre o Mail"), objectiveAdmission: 301,
                        explicitInputCurrent: { current.value })
        #expect(await router.routedTranscripts.isEmpty)
        #expect(await h.executor.executedSteps.isEmpty)
        // Fresh native gesture remains independently admitted. Direct API
        // callers without a desktop ticket preserve their existing path.
        await c.runTurn(transcript: typed("abre o Notas"), objectiveAdmission: 302)
        await c.runTurn(transcript: typed("abre o Notas"))
        #expect(await h.executor.executedSteps.count == 2)
        #expect(h.overlay.objective.events.filter { $0.0 == .began }.map { $0.2 } == [302])
        await c.stop()
    }
}
