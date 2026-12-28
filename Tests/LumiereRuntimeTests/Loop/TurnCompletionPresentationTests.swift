import Foundation
import Testing
import LumiereCore
import LumierePlatform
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
