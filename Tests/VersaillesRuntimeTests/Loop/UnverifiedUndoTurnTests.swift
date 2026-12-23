import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime
import VersaillesTestSupport

@Suite("Undo unavailable on Windows")
struct UnverifiedUndoTurnTests {
    @Test("Explicit undo does not route, read or execute another application")
    func explicitRollbackRefusal() async {
        let unexpected = LoopTestFixtures.step(.openApplication(name: "Other"))
        let router = FakeTurnRouter { _, _ in .local(steps: [unexpected]) }
        let harness = LoopTestHarness(router: router,
                                      configuration: SessionCoordinatorConfiguration(requiresVerifiedUndo: true))
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("desfaz a última alteração"))
        #expect(await router.routedTranscripts.isEmpty)
        #expect(await harness.executor.executedSteps.isEmpty)
        #expect(await harness.overlay.completionCount == 0)
        await harness.coordinator.stop()
    }

    @Test("A model-suggested Ctrl+Z does not run or earn a completion")
    func plannerShortcutRefusal() async throws {
        let shortcut = LoopTestFixtures.step(.press(try KeyCombo(key: "z", modifiers: [.command])))
        let router = FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.action(shortcut), .control(.done)])) }
        let harness = LoopTestHarness(router: router,
                                      configuration: SessionCoordinatorConfiguration(requiresVerifiedUndo: true))
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("revê o documento"))
        #expect(await harness.executor.executedSteps.isEmpty)
        #expect(await harness.overlay.completionCount == 0)
        await harness.coordinator.stop()
    }
}
