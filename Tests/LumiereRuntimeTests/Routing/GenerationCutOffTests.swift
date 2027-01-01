import Testing
import LumiereProviders
@testable import LumiereRuntime

@Suite("Incomplete model responses")
struct GenerationCutOffTests {
    // This fixture verifies the provider's end marker, not executor speed. Explicit
    // deadline arbitration is exercised separately. A broken stream still fails on hang.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false, nil] as [Bool?])
    func streamEnd(_ wasCut: Bool?) async throws {
        let upstream = AsyncThrowingStream<GenerationEvent, Error> { continuation in
            continuation.yield(.textDelta("partial"))
            continuation.yield(.finished(.init(model: "fixture", total: .zero, wasCut: wasCut)))
            continuation.finish()
        }
        let guarded = TextModelWait.guarding(
            upstream, limits: .default, providerID: "fixture", providerName: "Fixture", round: 0, report: nil,
            clock: ManualWaitClock().waitClock
        )
        var text = ""
        var finished = false
        var cut = false
        do {
            for try await event in guarded {
                switch event {
                case let .textDelta(value): text += value
                case .finished: finished = true
                }
            }
        } catch is GenerationCutOff {
            cut = true
        }
        #expect(text == "partial")
        #expect(finished == (wasCut != true))
        #expect(cut == (wasCut == true))
    }

    @Test(arguments: [true, false])
    func guardedPlanCannotPublishActionOrDoneFromCut(_ explicit: Bool) async throws {
        var config = StreamingPlanParserConfiguration()
        config.waitsForProviderEnd = true
        let parser = StreamingPlanParser(configuration: config)
        var events: [GenerationEvent] = [.textDelta("click @e1\ndone\n")]
        if explicit {
            events.append(.finished(.init(model: "fixture", total: .zero, wasCut: true)))
        }
        let stream = PlannerTestFixtures.throwingGenerationStream(events)
        var rejected = false
        do {
            for try await _ in parser.parse(stream, snapshot: PlannerTestFixtures.snapshot()) {
                Issue.record("A cut plan emitted a step")
            }
        } catch is GenerationCutOff { rejected = true }
        #expect(rejected)
    }

    @Test func guardedPlanCommitsAfterProviderSuccess() async throws {
        var config = StreamingPlanParserConfiguration()
        config.waitsForProviderEnd = true
        let parser = StreamingPlanParser(configuration: config)
        let stream = PlannerTestFixtures.throwingGenerationStream([
            .textDelta("click @e1\ndone\n"), .finished(.init(model: "fixture", total: .zero, wasCut: false))
        ])
        var steps: [PlannedStep] = []
        for try await step in parser.parse(stream, snapshot: PlannerTestFixtures.snapshot()) { steps.append(step) }
        #expect(PlannerTestFixtures.actions(from: steps).count == 1)
        #expect(PlannerTestFixtures.controls(from: steps) == [.done])
    }

    @Test func noRetryForCut() {
        #expect(!TextModelRetry.isLate(GenerationCutOff()))
        #expect(SpokenMessages.textModelFailure(GenerationCutOff(), preferredLanguages: ["pt-PT"]) != nil)
    }
}
