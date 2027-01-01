import Foundation
import Testing
import LumiereCore
import LumiereProviders
@testable import LumiereRuntime

/// Complete text/control is not part of the optional preview budget.
/// Test with synthetic deltas only; nothing calls a model or accesses a desktop.
@Suite("Bounded cumulative planner answer previews", .timeLimit(.minutes(1)))
struct AnswerPreviewBudgetTests {
    private static func snapshot() -> AccessibilitySnapshot {
        AccessibilitySnapshot(
            app: AppRef(bundleID: "fixture", name: "Fixture", pid: 7),
            windowTitle: "Synthetic", elements: [], capturedAt: Date(),
            truncated: false, focusedElement: nil)
    }

    @Test func earlyDeltasRemainImmediateAndCompleteAnswerRemainsExact() {
        var core = PlannerStreamCore(snapshot: Self.snapshot(), snapshotGeneration: 1,
                                     configuration: .init())
        let prefix = core.append("# fact\nanswer \"A capital")
        #expect(prefix.steps == [.answering(.init(text: "A capital", readsScreen: false))])
        let next = core.append(" é Cam")
        #expect(next.steps == [.answering(.init(text: "A capital é Cam", readsScreen: false))])
        let later = core.append("berra.\"")
        #expect(later.steps == [.answering(.init(text: "A capital é Camberra.", readsScreen: false))])
        #expect(core.append("\n").steps == [.control(.answer(.init(text: "A capital é Camberra.", readsScreen: false)))])
    }

    @Test func sixtyFiveThousandTinyDeltasStayBoundedForAnIdleConsumerAndCommitExactAnswer() async throws {
        let text = String(repeating: "x", count: 65_000)
        var config = StreamingPlanParserConfiguration()
        config.waitsForProviderEnd = true
        let (source, input) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        input.yield(.textDelta("# fact\nanswer \""))
        for character in text { input.yield(.textDelta(String(character))) }
        // Commands inside an answer or after its terminal line are not executable.
        input.yield(.textDelta("\npress cmd+p\"\nopen \"Fixture\"\ndone\n"))
        input.yield(.finished(.init(model: "fixture", total: .zero, wasCut: false)))
        input.finish()
        let parsed = StreamingPlanParser(configuration: config).parse(source, snapshot: Self.snapshot())
        var snapshots = 0, bytes = 0, controls: [PlannerControl] = []
        for try await step in parsed {
            switch step {
            case .answering(let answer):
                snapshots += 1
                bytes += answer.text.utf8.count
                #expect(!answer.readsScreen)
            case .control(let control): controls.append(control)
            case .action, .lineError: Issue.record("Answer preview emitted unexpected actionable/error step")
            }
        }
        #expect(snapshots > 8)
        #expect(snapshots <= PlannerStreamCore.maximumPreviewAttempts)
        #expect(bytes <= PlannerStreamCore.maximumPreviewBytes)
        #expect(controls == [.answer(.init(text: text + "\npress cmd+p", readsScreen: false))])
    }

    @Test func cutoffAfterManyPreviewsNeverCommitsAnswerOrAction() async throws {
        let (source, input) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        input.yield(.textDelta("answer \""))
        for _ in 0..<4_096 { input.yield(.textDelta("a")) }
        input.yield(.textDelta("\"\npress cmd+p\n"))
        input.yield(.finished(.init(model: "fixture", total: .zero, wasCut: true)))
        input.finish()
        var config = StreamingPlanParserConfiguration()
        config.waitsForProviderEnd = true
        var previews = 0, bytes = 0, failed = false
        do {
            for try await step in StreamingPlanParser(configuration: config).parse(source, snapshot: Self.snapshot()) {
                guard case .answering(let answer) = step else { Issue.record("Cut response committed a control/action"); continue }
                previews += 1
                bytes += answer.text.utf8.count
            }
        } catch is GenerationCutOff { failed = true }
        #expect(failed)
        #expect(previews > 0 && previews <= PlannerStreamCore.maximumPreviewAttempts)
        #expect(bytes <= PlannerStreamCore.maximumPreviewBytes)
    }
}
