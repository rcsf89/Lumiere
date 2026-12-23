import Foundation
import Testing
import VersaillesCore

@Suite("Local minimal action aggregate")
struct MinimalActionSummaryTests {
    @Test("Only closed categories and counts remain, even for sensitive arguments and errors")
    func contentIsNotRetained() {
        var summary = MinimalActionSummary()
        summary.record(action: .typeText(text: "synthetic-private-input", into: .element(.init(rawValue: "private-control"))),
                       result: .reportedSuccess, effectApplied: true)
        summary.record(action: .openApplication(name: "synthetic-private-app"),
                       result: .init(outcome: .failed(reason: "private-error-detail")), effectApplied: nil)
        summary.record(action: .openURL(URL(string: "https://example.invalid/secret?token=redacted-sample")!),
                       result: .dispatchReturned, effectApplied: nil)
        summary.record(action: .wait(milliseconds: 1), result: .skippedOrRefused, effectApplied: false)
        #expect(summary.count(.text) == 1)
        #expect(summary.count(.navigation) == 2)
        #expect(summary.count(.dispatchReturned) == 1)
        #expect(summary.count(.reportedFailure) == 1)
        #expect(summary.reportedEffects == 1)
        #expect(summary.unverifiedEffects == 2)
        let rendered = summary.localText + String(reflecting: summary)
        for word in ["synthetic-private-input", "private-control", "synthetic-private-app",
                     "private-error-detail", "example.invalid", "token=redacted-sample"] {
            #expect(!rendered.contains(word))
        }
    }

    @Test("The journal aggregate survives entry eviction and resets on clear")
    func lifecycle() async {
        let journal = ActionJournal(maxEntries: 1)
        let first = ActionStep(id: UUID(), action: .openApplication(name: "fictitious"), origin: .planner)
        let second = ActionStep(id: UUID(), action: .typeText(text: "placeholder", into: nil), origin: .planner)
        await journal.record(step: first, outcome: .success, duration: .zero)
        await journal.record(step: second, outcome: .cancelled, duration: .zero, effectApplied: true)
        let report = await journal.minimizedSummary()
        #expect(await journal.count() == 1)
        #expect(report.count(.navigation) == 1)
        #expect(report.count(.text) == 1)
        #expect(report.count(.interrupted) == 1)
        #expect(report.reportedEffects == 1)
        #expect(report.unverifiedEffects == 1) // no effect inferred simply from a success label
        await journal.clear()
        let cleared = await journal.minimizedSummary()
        #expect(cleared.count(.text) == 0)
        #expect(cleared.count(.navigation) == 0)
        #expect(cleared.reportedEffects == 0)
    }
}
