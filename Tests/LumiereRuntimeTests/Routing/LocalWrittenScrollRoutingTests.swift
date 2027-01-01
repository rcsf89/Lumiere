import Foundation
import Testing
@testable import LumiereRuntime
import LumiereCore
import LumiereProviders
import LumiereTestSupport

/// Complete typed local scrolls should still go through the ordinary router and
/// provenance boundary, with no decision or generator request.
@Suite struct LocalWrittenScrollRoutingTests {
    @Test(arguments: [("scroll down", "en-US", -400), ("scroll up please", "en-US", 400),
                      ("desce a página", "pt-PT", -400), ("sobe a página", "pt-PT", 400)])
    func completeWrittenScrollRemainsLocal(text: String, locale: String, dy: Int) async throws {
        let decision = FakeDecisionProvider(failure: .network("No decision call allowed"))
        let planner = FakeGeneratorProvider(failure: .network("No planner call allowed"))
        // Match Windows' non-speculative route; the same explicit typed request and
        // current snapshot reach the normal provenance construction, never an executor.
        let router = TurnRouterEngine(decisionProvider: decision, generator: planner, plannerSpeculationEnabled: false)
        let snapshot = AccessibilitySnapshot(app: AppRef(bundleID: "synthetic.window", name: "Fixture", pid: 3),
            elements: [], capturedAt: Date())
        let transcript = Transcript(id: UUID(), text: text, isFinal: true, locale: locale, startedAt: Date(), updatedAt: Date(),
                                    providerID: FastPathEngine.typedProviderID, origin: .typed)
        let result = try await router.route(transcript: transcript, snapshot: snapshot, screenImage: nil,
            context: RouterSessionContext(sessionOpen: false, snapshotGeneration: 42), speculated: nil)
        guard case let .steps(steps, metrics, route) = result else { Issue.record("Expected local route"); return }
        #expect(route == .local)
        #expect(!metrics.usedPlannerFallback)
        #expect(steps.count == 1)
        #expect(steps.first?.action == .scroll(target: .focused, dx: 0, dy: Double(dy)))
        #expect(steps.first?.origin == .fastPath)
        #expect(steps.first?.provenance?.snapshotGeneration == 42)
        #expect(await decision.recordedRequests().isEmpty)
        #expect(await decision.warmUpCount() == 0)
        #expect(planner.recordedRequests().isEmpty)
    }
}
