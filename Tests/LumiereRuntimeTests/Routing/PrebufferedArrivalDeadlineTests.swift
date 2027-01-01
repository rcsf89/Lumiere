import Foundation
import Testing
import LumiereProviders
@testable import LumiereRuntime

/// The deadline is about when the guard *observes* a delta, not when a fixture
/// enqueued it upstream. This does not diagnose the scheduler on any prior run.
@Suite("An already-buffered response does not bypass the real first-text deadline", .timeLimit(.minutes(1)))
struct PrebufferedArrivalDeadlineTests {
    private final class FirstThenFixed: @unchecked Sendable {
        private let lock = NSLock()
        private let start = ContinuousClock.now
        private var first = true
        private let after: Duration
        init(after: Duration) { self.after = after }
        func now() -> ContinuousClock.Instant {
            lock.withLock {
                if first { first = false; return start }
                return start.advanced(by: after)
            }
        }
    }

    @Test(arguments: [true, false, nil] as [Bool?])
    func queuedResponseAtTheOriginalBoundaryIsStillLate(_ wasCut: Bool?) async throws {
        let limits = TextModelWaitLimits.default
        #expect(limits.firstText == .seconds(15))
        let clock = FirstThenFixed(after: limits.firstText)
        let parked = ManualWaitClock()
        let input = AsyncThrowingStream<GenerationEvent, Error> { c in
            c.yield(.textDelta("partial"))
            c.yield(.finished(.init(model: "fixture", total: .zero, wasCut: wasCut)))
            c.finish()
        }
        let stream = TextModelWait.guarding(input, limits: limits, providerID: "fixture",
            providerName: "Fixture", round: 0, report: nil,
            clock: .init(now: { clock.now() }, sleep: { _ in try await parked.sleep(for: .seconds(1)) }))
        var observed = 0
        do {
            for try await _ in stream { observed += 1 }
            Issue.record("The original first-text deadline did not win")
        } catch let error as TextModelTimedOut {
            #expect(error.phase == .firstText && error.limit == .seconds(15))
        }
        #expect(observed == 0)
    }
}
