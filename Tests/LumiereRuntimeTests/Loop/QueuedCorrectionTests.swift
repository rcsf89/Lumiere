import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Request correction fences pending effects", .timeLimit(.minutes(1)))
struct QueuedCorrectionTests {
    @Test("Completed A remains; B waiting at a delayed gate is not dispatched; replacement C runs")
    func correctionBeforeDispatch() async {
        let a = LoopTestFixtures.step(.wait(milliseconds: 1))
        let b = LoopTestFixtures.step(.wait(milliseconds: 2))
        let c = LoopTestFixtures.step(.wait(milliseconds: 3))
        let latch = LoopLatch()
        let router = FakeTurnRouter { transcript, _ in
            .local(steps: transcript.text == "pedido inicial" ? [a, b] : [c])
        }
        let gate = FakeStepGate { step, _ in
            if step.id == b.id { await latch.enterAndWait() } // deliberately non-cooperative
            return .allow
        }
        let h = LoopTestHarness(router: router, gate: gate)
        await h.coordinator.handleTranscript(LoopTestFixtures.transcript("pedido inicial", locale: "pt-PT"))
        let entered = await latch.waitUntilEntered()
        #expect(entered)
        #expect(await h.executor.executedSteps.map(\.id) == [a.id])
        await h.coordinator.handleTranscript(LoopTestFixtures.transcript("faz a alternativa", locale: "pt-PT"))
        await latch.open()
        #expect(await waitUntil { await h.executor.executedSteps.map(\.id) == [a.id, c.id] })
        #expect(await h.executor.maxConcurrentExecutions == 1)
        await h.coordinator.stop()
    }

    @Test("An observer that returns after correction cannot hand its old action to the executor")
    func staleObserverCannotDispatch() async {
        let b = LoopTestFixtures.step(.click(target: .element(ElementID(rawValue: "e1")), button: .left, count: 1))
        let c = LoopTestFixtures.step(.wait(milliseconds: 3))
        let latch = LoopLatch()
        let observer = FakeObserver()
        await observer.holdNextListen(on: latch)
        let router = FakeTurnRouter { transcript, _ in
            .local(steps: transcript.text == "pedido inicial" ? [b] : [c])
        }
        let h = LoopTestHarness(observer: observer, router: router)
        await h.coordinator.handleTranscript(LoopTestFixtures.transcript("pedido inicial", locale: "pt-PT"))
        #expect(await latch.waitUntilEntered())
        #expect(await h.executor.executedSteps.isEmpty)
        await h.coordinator.handleTranscript(LoopTestFixtures.transcript("faz a alternativa", locale: "pt-PT"))
        await latch.open()
        #expect(await waitUntil {
            let executing = await h.coordinator.isCurrentlyExecutingStep
            let ids = await h.executor.executedSteps.map(\.id)
            return !executing && ids == [c.id]
        })
        await h.coordinator.stop()
    }

    @Test("A late completion after replacement baseline belongs neither to its history nor to undo")
    func lateExecutorResultCannotContinueOldPlan() async {
        let a = LoopTestFixtures.step(.wait(milliseconds: 1))
        let queued = LoopTestFixtures.step(.wait(milliseconds: 2))
        let c = LoopTestFixtures.step(.wait(milliseconds: 3))
        let executionLatch = LoopLatch(), replacementRouteLatch = LoopLatch()
        let executor = FakeStepExecutor(customHandler: { step in
            if step.id == a.id { await executionLatch.enterAndWait() } // ignored cancellation
            return ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: true)
        })
        let router = FakeTurnRouter { transcript, _ in
            if transcript.text == "pedido inicial" { return .local(steps: [a, queued]) }
            // Routing occurs after the replacement's own journal baseline.
            await replacementRouteLatch.enterAndWait()
            return .local(steps: [c])
        }
        let h = LoopTestHarness(router: router, executor: executor)
        await h.coordinator.handleTranscript(LoopTestFixtures.transcript("pedido inicial", locale: "pt-PT"))
        #expect(await executionLatch.waitUntilEntered())
        await h.coordinator.handleTranscript(LoopTestFixtures.transcript("faz a alternativa", locale: "pt-PT"))
        #expect(await replacementRouteLatch.waitUntilEntered())
        // Deliberately release A only AFTER C's route and baseline exist.
        await executionLatch.open()
        #expect(await waitUntil { await !h.coordinator.isCurrentlyExecutingStep })
        #expect(await h.coordinator.currentTurnHistory().isEmpty)
        #expect(await h.journal.entries().isEmpty)
        #expect(await h.journal.lastUndoable() == nil)
        #expect(await router.routedContexts.last?.history.isEmpty == true)
        await replacementRouteLatch.open()
        #expect(await waitUntil {
            let executing = await h.coordinator.isCurrentlyExecutingStep
            let ids = await executor.executedSteps.map(\.id)
            return !executing && ids == [a.id, c.id]
        })
        #expect(await waitUntil { await h.journal.entries().map(\.stepID) == [c.id] })
        #expect(await h.coordinator.currentTurnHistory().map(\.stepID) == [c.id])
        await h.coordinator.stop()
    }

    @Test("Correction is not consent; the discarded card cannot approve its replacement")
    func staleQuestionCannotApproveReplacement() async {
        let a = LoopTestFixtures.step(.wait(milliseconds: 1))
        let b = LoopTestFixtures.step(.click(target: .element(ElementID(rawValue: "e3")), button: .left, count: 1))
        let c = LoopTestFixtures.step(.click(target: .element(ElementID(rawValue: "e1")), button: .left, count: 1))
        let oldID = UUID(), freshID = UUID()
        let router = FakeTurnRouter { transcript, _ in
            .local(steps: transcript.text == "pedido inicial" ? [a, b] : [c])
        }
        let gate = FakeStepGate { step, _ in
            if step.id == a.id { return .allow }
            return .confirm(request: ConfirmationRequest(id: step.id == b.id ? oldID : freshID,
                summary: "Confirmar esta ação?", risk: .high, step: step,
                expiresAt: Date().addingTimeInterval(60)))
        }
        let overlay = LoopFakeOverlay(confirmationBehavior: .hang)
        let h = LoopTestHarness(router: router, gate: gate, overlay: overlay)
        await h.coordinator.handleTranscript(LoopTestFixtures.transcript("pedido inicial", locale: "pt-PT"))
        #expect(await waitUntil { await overlay.confirmationRequests.last?.id == oldID })
        #expect(await h.executor.executedSteps.map(\.id) == [a.id])
        await h.coordinator.handleTranscript(LoopTestFixtures.transcript("faz a alternativa", locale: "pt-PT"))
        #expect(await waitUntil { await overlay.confirmationRequests.last?.id == freshID })
        await h.coordinator.resolveConfirmation(id: oldID, approved: true)
        #expect(await h.coordinator.hasPendingConfirmation)
        #expect(await h.executor.executedSteps.map(\.id) == [a.id])
        await h.coordinator.resolveConfirmation(id: freshID, approved: true)
        #expect(await waitUntil { await h.executor.executedSteps.map(\.id) == [a.id, c.id] })
        await h.coordinator.stop()
    }
}
