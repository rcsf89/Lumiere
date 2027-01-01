import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Completion is a turn-scoped presentation, not an idle state")
struct TurnCompletionPresentationTests {
    @Test("An applied action receives one completion and the next empty turn cannot reuse it")
    func completionBelongsToTheTurn() async {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { transcript, _ in
            transcript.text == "abre o Notas"
                ? .planner(stream: makePlannedStream([.action(open), .control(.done)]))
                : .planner(stream: makePlannedStream([.control(.done)]))
        }
        let harness = LoopTestHarness(router: router)
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("abre o Notas"))
        #expect(await harness.coordinator.state == .idle)
        #expect(await harness.overlay.completionCount == 1)
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("outra tarefa"))
        #expect(await harness.overlay.completionCount == 1)
        await harness.coordinator.stop()
        #expect(await harness.overlay.completionCount == 1)
    }

    @Test("Only the native typed admission gets correlated terminal evidence")
    func typedProgressAdmission() async {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { transcript, _ in
            transcript.text == "abre o Notas"
                ? .planner(stream: makePlannedStream([.action(open), .control(.done)]))
                : .planner(stream: makePlannedStream([.control(.done)]))
        }
        let harness = LoopTestHarness(router: router)
        var a = LoopTestFixtures.transcript("abre o Notas")
        a.origin = .typed
        await harness.coordinator.runTurn(transcript: a, objectiveAdmission: 17)
        let first = harness.overlay.objective.events
        #expect(first.map { $0.0 } == [.began, .appliedLocally, .completedLocally, .finished])
        #expect(Set(first.map { $0.1 }).count == 1)
        #expect(first.allSatisfy { $0.2 == 17 })
        var b = LoopTestFixtures.transcript("outra tarefa")
        b.origin = .typed
        await harness.coordinator.runTurn(transcript: b, objectiveAdmission: 18)
        let second = Array(harness.overlay.objective.events.dropFirst(first.count))
        // A bare "done" without any action is explicitly incomplete, not evidence from the first request.
        #expect(second.map { $0.0 } == [.began, .incomplete, .finished])
        #expect(await harness.executor.executedSteps.map(\.id) == [open.id])
        #expect(Set(second.map { $0.1 }).count == 1)
        #expect(second.first?.1 != first.first?.1)
        #expect(second.allSatisfy { $0.2 == 18 })
        await harness.coordinator.stop()
    }

    @Test("Scroll veto is deny-only and cannot cross a task, window, or input mode")
    func directionalVetoBoundaries() {
        let frame = Rect(x: 0, y: 0, width: 100, height: 100)
        let a = WindowCaptureIdentity(pid: 8, token: 10, frame: frame)
        let b = WindowCaptureIdentity(pid: 8, token: 11, frame: frame)
        let down = Action.scroll(target: .focused, dx: 0, dy: -100)
        let up = Action.scroll(target: .focused, dx: 0, dy: 100)
        var veto = ScopedContinuousScrollVeto(window: a)
        veto.forbid(upward: false)
        #expect(!veto.permits(down, in: a))
        #expect(veto.permits(up, in: a))
        #expect(!veto.permits(up, in: b))
        #expect(!veto.permits(up, in: nil))
        #expect(!veto.permits(.typeText(text: "não", into: nil), in: a))
        #expect(!veto.permits(.scroll(target: .focused, dx: 1, dy: 100), in: a))
        veto.forbid(upward: true)
        #expect(!veto.permits(up, in: a))
        #expect(ScopedContinuousScrollVeto(window: b).permits(down, in: b))
    }

    @Test("A replacement session rejects the old session's capture even if admission numbers coincide")
    func replacedSessionRejectsPriorCapture() async throws {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let old = LoopTestHarness(router: FakeTurnRouter { _, _ in .local(steps: [open]) })
        await old.coordinator.beginListening(objectiveAdmission: 7)
        let prior = try #require(await old.voice.captureID)
        await old.coordinator.stop()
        let router = FakeTurnRouter { _, _ in .local(steps: [open]) }
        let current = LoopTestHarness(router: router)
        await current.coordinator.beginListening(objectiveAdmission: 7)
        let fresh = try #require(await current.voice.captureID)
        #expect(prior != fresh)
        var event = LoopTestFixtures.transcript("abre o Notas")
        event.origin = .shortcut
        event.localVoiceCaptureID = prior
        for final in [false, true] {
            event.isFinal = final
            await current.coordinator.handleVoiceEvent(.transcript(event))
        }
        #expect(await router.routedTranscripts.isEmpty)
        #expect(await current.executor.executedSteps.isEmpty)
        event.localVoiceCaptureID = fresh
        await current.coordinator.handleVoiceEvent(.transcript(event))
        #expect(await waitUntil { await current.executor.executedSteps.count == 1 })
        #expect(await router.routedTranscripts.count == 1)
        await current.coordinator.stop()
    }

    @Test("An old capture, including queued partial and repeated final after Stop, cannot route or act")
    func staleVoiceCannotBecomeNormalInput() async throws {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .local(steps: [open]) }
        let h = LoopTestHarness(router: router)
        await h.coordinator.beginListening(objectiveAdmission: 71)
        let old = try #require(await h.voice.captureID)
        await h.coordinator.interrupt(source: .ui)
        await h.coordinator.beginListening(objectiveAdmission: 72)
        let fresh = try #require(await h.voice.captureID)
        #expect(fresh != old)
        var voice = LoopTestFixtures.transcript("abre o Notas")
        voice.origin = .shortcut
        voice.localVoiceCaptureID = old
        voice.isFinal = false
        await h.coordinator.handleVoiceEvent(.transcript(voice))
        voice.isFinal = true
        await h.coordinator.handleVoiceEvent(.transcript(voice))
        await h.coordinator.runTurn(transcript: voice, objectiveAdmission: 72)
        #expect(await router.routedTranscripts.isEmpty)
        #expect(await h.executor.executedSteps.isEmpty)
        #expect(h.overlay.objective.events.isEmpty)
        voice.localVoiceCaptureID = fresh
        await h.coordinator.handleVoiceEvent(.transcript(voice))
        await h.coordinator.handleVoiceEvent(.transcript(voice))
        #expect(await waitUntil { await h.executor.executedSteps.count == 1 })
        #expect(await router.routedTranscripts.count == 1)
        #expect(h.overlay.objective.events.filter { $0.0 == .began }.map { $0.2 } == [72])
        await h.coordinator.stop()
    }

    @Test("Accessible voice gets an exact reading ticket, never an objective; old captures cannot acquire the next ticket")
    func replyOnlyVoiceProvenance() async throws {
        let router = FakeTurnRouter { _, _ in
            .planner(stream: makePlannedStream([.control(.answer(PlannerAnswer(text: "Exemplo da resposta.", readsScreen: false)))]))
        }
        let h = LoopTestHarness(router: router, replyOutputPolicy: .localOnly)
        await h.coordinator.beginListening(replyAdmission: 90)
        let old = try #require(await h.voice.captureID)
        await h.coordinator.interrupt(source: .ui)
        await h.coordinator.beginListening(replyAdmission: 91)
        let fresh = try #require(await h.voice.captureID)
        #expect(old != fresh)
        var voice = LoopTestFixtures.transcript("Qual é o exemplo?")
        voice.origin = .shortcut
        voice.localVoiceCaptureID = old
        await h.coordinator.handleVoiceEvent(.transcript(voice))
        #expect(await h.overlay.renderedReplies.isEmpty)
        #expect(h.overlay.replies.bindings.isEmpty)
        voice.localVoiceCaptureID = fresh
        await h.coordinator.handleVoiceEvent(.transcript(voice))
        #expect(await waitUntil { await h.overlay.renderedReplies.count > 0 })
        let bindings=h.overlay.replies.bindings
        #expect(bindings.count == 1 && bindings.first?.0 == 91 && bindings.first?.2 == .localOnly)
        let answers=await h.overlay.renderedReplies
        #expect(answers.allSatisfy { $0.0 == 91 && $0.1 == bindings.first?.1 })
        #expect(h.overlay.objective.events.isEmpty)
        #expect(await h.executor.executedSteps.isEmpty)
        await h.coordinator.stop()
    }

    @Test("A voice turn without the native microphone ticket can work without a progress pulse")
    func untaggedVoiceRemainsAnOrdinaryTurn() async {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .local(steps: [open]) }
        let h = LoopTestHarness(router: router)
        var voice = LoopTestFixtures.transcript("abre o Notas")
        voice.origin = .shortcut
        await h.coordinator.runTurn(transcript: voice, objectiveAdmission: 79)
        #expect(await h.executor.executedSteps.count == 1)
        #expect(h.overlay.objective.events.isEmpty)
        await h.coordinator.stop()
    }

    @Test("A success result without an applied effect does not earn completion")
    func noEffect() async {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.action(open), .control(.done)])) }
        let executor = FakeStepExecutor(customHandler: { step in
            ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: false)
        })
        let harness = LoopTestHarness(router: router, executor: executor)
        var typed = LoopTestFixtures.transcript("abre o Notas")
        typed.origin = .typed
        await harness.coordinator.runTurn(transcript: typed, objectiveAdmission: 19)
        #expect(await executor.executedSteps.map(\.id) == [open.id])
        #expect(harness.overlay.objective.events.contains { $0.0 == .incomplete })
        #expect(!harness.overlay.objective.events.contains { $0.0 == .appliedLocally || $0.0 == .completedLocally })
        #expect(await harness.overlay.completionCount == 0)
        await harness.coordinator.stop()
    }

    @Test("An applied first step cannot hide a failure in the same direct turn")
    func failedAfterAppliedStep() async {
        let first = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let second = LoopTestFixtures.step(.openApplication(name: "Mail"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .local(steps: [first, second]) }
        let executor = FakeStepExecutor(customHandler: { step in
            let applied = step.id == first.id
            return ActionExecutionResult(step: step, outcome: applied ? .success : .failed(reason: "indisponível"),
                                         duration: .zero, effectApplied: applied)
        })
        let harness = LoopTestHarness(router: router, executor: executor)
        var typed = LoopTestFixtures.transcript("abre as aplicações")
        typed.origin = .typed
        await harness.coordinator.runTurn(transcript: typed, objectiveAdmission: 20)
        #expect(await executor.executedSteps.map(\.id) == [first.id, second.id])
        #expect(harness.overlay.objective.events.contains { $0.0 == .appliedLocally })
        #expect(harness.overlay.objective.events.contains { $0.0 == .incomplete })
        #expect(!harness.overlay.objective.events.contains { $0.0 == .completedLocally })
        #expect(await harness.overlay.completionCount == 0)
        await harness.coordinator.stop()
    }

    @Test("An unmatched or no-effect receipt cannot release a dependent step or a completion")
    func dependentStepRequiresItsOwnReceipt() async {
        let first = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let next = LoopTestFixtures.step(.openApplication(name: "Mail"), origin: .fastPath)
        for scenario in 0..<3 {
            let router = FakeTurnRouter { _, _ in .local(steps: [first, next]) }
            let executor = FakeStepExecutor(customHandler: { step in
                var receipt = step
                if scenario == 0 { receipt.id = next.id }
                if scenario == 1 { receipt.action = next.action }
                return ActionExecutionResult(step: receipt, outcome: .success, duration: .zero, effectApplied: scenario != 2)
            })
            let h = LoopTestHarness(router: router, executor: executor)
            var typed = LoopTestFixtures.transcript("abre as aplicações")
            typed.origin = .typed
            await h.coordinator.runTurn(transcript: typed, objectiveAdmission: 26)
            #expect(await executor.executedSteps.map(\.id) == [first.id])
            #expect(h.overlay.objective.events.contains { $0.0 == .incomplete })
            #expect(!h.overlay.objective.events.contains { $0.0 == .appliedLocally || $0.0 == .completedLocally })
            #expect(await h.overlay.completionCount == 0)
            await h.coordinator.stop()
        }
    }

    private actor DelayedPlayback: MediaPlaybackProbing {
        let gate = LoopLatch()
        var first = true
        func isAudioPlaying() async -> Bool? {
            if first { first = false; await gate.enterAndWait() }
            return true
        }
        func isAnySoundPlaying() async -> Bool? { false }
    }

    @Test("A voice final already waiting for context cannot overtake the keyboard correction")
    func textSupersedesInFlightVoice() async {
        let sound = DelayedPlayback()
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .local(steps: [open]) }
        let h = LoopTestHarness(router: router, mediaPlayback: sound)
        await h.coordinator.beginListening()
        let old = Task {
            var spoken = LoopTestFixtures.transcript("pausa")
            spoken.origin = .shortcut
            await h.coordinator.handleVoiceEvent(.transcript(spoken))
        }
        #expect(await sound.gate.waitUntilEntered())
        var correction = LoopTestFixtures.transcript("abre o Notas")
        correction.origin = .typed
        await h.coordinator.runTurn(transcript: correction, objectiveAdmission: 27)
        await sound.gate.open()
        await old.value
        #expect(await router.routedTranscripts.map(\.text) == [correction.text])
        #expect(await h.executor.executedSteps.map(\.id) == [open.id])
        await h.coordinator.stop()
    }

    @Test("Waiting alone is not evidence that the requested job was done")
    func waitIsNotAnEffect() async {
        let step = LoopTestFixtures.step(.wait(milliseconds: 1), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .local(steps: [step]) }
        let harness = LoopTestHarness(router: router)
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("aguarda"))
        #expect(await harness.overlay.completionCount == 0)
        await harness.coordinator.stop()
    }
    @Test("Losing the approved scope terminates before a second planner action or another round")
    func safetyStopAfterScopeLoss() async {
        let first = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let next = LoopTestFixtures.step(.openApplication(name: "Mail"), origin: .fastPath)
        let router = FakeTurnRouter(
            routeHandler: { _, _ in .planner(stream: makePlannedStream([.action(first), .action(next)])) },
            continueHandler: { _, _ in makePlannedStream([.action(next), .control(.done)]) })
        let executor = FakeStepExecutor(customHandler: { step in
            ActionExecutionResult(step: step, outcome: .failed(reason: "scope lost"), duration: .zero,
                                  interruptSource: .safety, effectApplied: true)
        })
        let harness = LoopTestHarness(router: router, executor: executor)
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("abre as aplicações"))
        #expect(await executor.executedSteps.map(\.id) == [first.id])
        #expect(await router.continuationContexts.isEmpty)
        #expect(await harness.overlay.states.contains { $0.0 == .interrupted })
        #expect(await harness.overlay.completionCount == 0)
        await harness.coordinator.stop()
    }

    @Test("A newer native gesture fences old speech before its Swift turn starts, preserving unbound speech")
    func nativeReplySpeechFencePrecedesActorIngress() async {
        final class NativeReplyTicket: @unchecked Sendable {
            private let lock = NSLock()
            private var ticket: UInt64 = 700
            func change(_ value: UInt64) { lock.withLock { ticket = value } }
            func accepts(_ value: UInt64) -> Bool { lock.withLock { ticket == value } }
        }
        let ticket = NativeReplyTicket()
        let hold = LoopLatch()
        let overlay = LoopFakeOverlay(holdScopedAnswer: hold)
        let h = LoopTestHarness(router: FakeTurnRouter { _, _ in
            .planner(stream: makePlannedStream([.control(.answer(PlannerAnswer(text: "Resposta de exemplo.", readsScreen: false)))]))
        }, overlay: overlay, replyAdmissionCurrent: { ticket.accepts($0) })
        var input=LoopTestFixtures.transcript("Qual é o exemplo?")
        input.origin = .typed
        let typed = input
        let first = Task { await h.coordinator.runTurn(transcript: typed, objectiveAdmission: 700) }
        let entered = await hold.waitUntilEntered()
        #expect(entered)
        if entered { ticket.change(701) } // newer native gesture, no Swift ingress yet
        await hold.open()
        await first.value
        if entered {
            #expect(await h.voice.spokenTexts.isEmpty)
            await h.coordinator.runTurn(transcript: typed, objectiveAdmission: 701)
            #expect(await h.voice.spokenTexts.count == 1)
            ticket.change(0) // no native ticket, direct CLI/system path still works
            await h.coordinator.runTurn(transcript: typed)
            #expect(await h.voice.spokenTexts.count == 2)
        }
        await h.coordinator.stop()
    }

    @Test("An abandoned question renderer cannot rebind the successor's listening capture")
    func staleAutomaticReopenDoesNotClobberNewCapture() async throws {
        let hold = LoopLatch()
        let refused = SessionActivityFlag(false)
        let overlay = LoopFakeOverlay(holdScopedAnswer: hold)
        let router = FakeTurnRouter { _, _ in
            .planner(stream: makePlannedStream([.control(.ask("Qual a nota?"))]))
        }
        let h = LoopTestHarness(router: router, overlay: overlay,
            diagnostics: { line in if line == "voice.reopen.superseded" { refused.value = true } })
        await h.coordinator.beginListening(replyAdmission: 500)
        let old = try #require(await h.voice.captureID)
        var input = LoopTestFixtures.transcript("Encontra a nota.")
        input.origin = .shortcut
        input.localVoiceCaptureID = old
        await h.coordinator.handleVoiceEvent(.transcript(input))
        // The abandoned turn is parked after setting openingVoice, before it
        // could create the follow-up capture. Stop and a new gesture win.
        let entered = await hold.waitUntilEntered()
        #expect(entered)
        if !entered { await hold.open(); await h.coordinator.stop(); return }
        await h.coordinator.interrupt(source: .ui)
        await h.coordinator.beginListening(replyAdmission: 501)
        let newer = try #require(await h.voice.captureID)
        #expect(newer != old)
        await hold.open()
        // Event-backed barrier: ensure the old renderer has actually reached
        // the stale re-open guard before delivering the successor's final.
        #expect(await waitUntil { refused.value })
        #expect(await h.voice.startListeningCount == 2)
        input.text = "Procura a outra nota."
        input.localVoiceCaptureID = newer
        await h.coordinator.handleVoiceEvent(.transcript(input))
        #expect(await waitUntil { h.overlay.replies.bindings.contains { $0.0 == 501 } })
        #expect(h.overlay.objective.events.isEmpty)
        await h.coordinator.stop()
    }

    @Test("An interrupted presentation returning after a new listening window cannot stop its voice")
    func staleInterruptionDoesNotReachNewGeneration() async {
        let hold = LoopLatch()
        let harness = LoopTestHarness(router: FakeTurnRouter { _, _ in .ignore },
                                      overlay: LoopFakeOverlay(holdInterruption: hold))

        // Start at generation zero; the interrupted presenter owns the transition to generation one.
        let interrupted = Task {
            await harness.coordinator.triggerPostExecutionInterrupt(source: .safety, generation: 0)
        }
        let entered = await hold.waitUntilEntered()
        #expect(entered)
        if entered {
            await harness.coordinator.beginListening()
            #expect(await harness.coordinator.state == .listening)
        }
        await hold.open()
        await interrupted.value
        if entered {
            #expect(await harness.voice.stopSpeakingCount == 0)
            #expect(await harness.coordinator.state == .listening)
            #expect(await harness.overlay.states.last?.0 == .listening)
        }
        await harness.coordinator.stop()
    }

}
