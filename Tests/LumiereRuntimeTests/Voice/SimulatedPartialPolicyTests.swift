import Foundation
import Testing
@testable import LumiereRuntime

@Suite struct SimulatedPartialPolicyTests {
    @Test func cadenceRespectsMinimumIntervalAndCap() {
        let policy = SimulatedPartialPolicy(minimumAudio: .milliseconds(600),
                                            interval: .milliseconds(500), maxPartials: 3)
        #expect(!policy.shouldDecode(audioElapsed: .milliseconds(500), lastDecodeAt: nil, partialsEmitted: 0))
        #expect(policy.shouldDecode(audioElapsed: .milliseconds(600), lastDecodeAt: nil, partialsEmitted: 0))
        #expect(!policy.shouldDecode(audioElapsed: .milliseconds(900), lastDecodeAt: .milliseconds(600), partialsEmitted: 1))
        #expect(policy.shouldDecode(audioElapsed: .milliseconds(1100), lastDecodeAt: .milliseconds(600), partialsEmitted: 1))
        #expect(!policy.shouldDecode(audioElapsed: .seconds(9), lastDecodeAt: .seconds(1), partialsEmitted: 3))
    }

    @Test func stablePrefixNeedsVotesAndHoldsBackTail() {
        var tracker = SimulatedPartialTracker()
        // First decode: no votes yet, nothing published.
        #expect(tracker.record(words: ["abre", "o", "ficheiro"], audioElapsed: .milliseconds(600)) == nil)
        // Second identical decode: first word stable (tail of 2 held back).
        #expect(tracker.record(words: ["abre", "o", "ficheiro"], audioElapsed: .milliseconds(1100)) == "abre")
        // Growth publishes more, never revises stable prefix.
        #expect(tracker.record(words: ["abre", "o", "ficheiro", "agora", "mesmo"],
                               audioElapsed: .milliseconds(1600)) == "abre o ficheiro")
    }

    @Test func revisionInTailDoesNotPublish() {
        var tracker = SimulatedPartialTracker()
        _ = tracker.record(words: ["apaga", "esse", "ficheiro"], audioElapsed: .milliseconds(600))
        _ = tracker.record(words: ["apaga", "esse", "ficheiro"], audioElapsed: .milliseconds(1100))
        // Tail word changes: stable prefix unchanged, nothing new.
        #expect(tracker.record(words: ["apaga", "esse", "documento"], audioElapsed: .milliseconds(1600)) == nil)
        #expect(tracker.stableWords == ["apaga"])
    }

    @Test func invalidInputsSanitised() {
        let policy = SimulatedPartialPolicy(minimumAudio: .milliseconds(-5), interval: .zero,
                                            maxPartials: -1, unstableTailWords: -2, stabilityVotes: 0)
        #expect(policy.minimumAudio == .zero)
        #expect(policy.interval >= .milliseconds(50))
        #expect(policy.maxPartials == 0)
        #expect(!policy.shouldDecode(audioElapsed: .seconds(5), lastDecodeAt: nil, partialsEmitted: 0))
    }
}
