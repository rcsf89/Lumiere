import Foundation

/// Pure scheduling policy for simulated partial transcripts from an offline
/// (non-streaming) recognizer such as sherpa-onnx Parakeet TDT on Windows.
///
/// The offline decoder only answers whole buffers, so partials are simulated by
/// re-decoding a growing prefix on a cadence. This type decides *when* a prefix
/// decode is worth its CPU and which words are stable enough to publish; it does
/// no audio, inference, or I/O. See docs/STT-PTPT-PLAN.md.
///
/// Invariants:
/// - A partial is never final and never authorises an action by itself; the
///   final decode of the endpointed utterance remains the only authority.
/// - Published words only grow by a stable prefix: a later partial may revise
///   the unstable tail, never words already published as stable.
/// - CPU is bounded: minimum audio, minimum interval, and a hard cap on
///   prefix decodes per utterance; past the cap only the final decode runs.
struct SimulatedPartialPolicy: Sendable {
    /// Audio needed before the first prefix decode (shorter prefixes decode to noise).
    var minimumAudio: Duration = .milliseconds(600)
    /// Minimum audio-time between prefix decodes.
    var interval: Duration = .milliseconds(500)
    /// Hard cap on prefix decodes per utterance (final decode excluded).
    var maxPartials: Int = 24
    /// Trailing words held back as unstable (the decoder revises the tail most).
    var unstableTailWords: Int = 2
    /// A word must appear identically in this many consecutive decodes to be stable.
    var stabilityVotes: Int = 2

    init(minimumAudio: Duration = .milliseconds(600),
         interval: Duration = .milliseconds(500),
         maxPartials: Int = 24,
         unstableTailWords: Int = 2,
         stabilityVotes: Int = 2) {
        self.minimumAudio = max(.zero, minimumAudio)
        self.interval = max(.milliseconds(50), interval)
        self.maxPartials = max(0, maxPartials)
        self.unstableTailWords = max(0, unstableTailWords)
        self.stabilityVotes = max(1, stabilityVotes)
    }

    /// Whether a prefix decode should run at `audioElapsed` given the last one.
    func shouldDecode(audioElapsed: Duration, lastDecodeAt: Duration?, partialsEmitted: Int) -> Bool {
        guard partialsEmitted < maxPartials, audioElapsed >= minimumAudio else { return false }
        guard let lastDecodeAt else { return true }
        return audioElapsed - lastDecodeAt >= interval
    }
}

/// Tracks consecutive prefix decodes and splits words into stable prefix + tail.
struct SimulatedPartialTracker: Sendable {
    let policy: SimulatedPartialPolicy
    private(set) var stableWords: [String] = []
    private var previousWords: [String] = []
    private var votes: [Int] = []
    private(set) var partialsEmitted = 0
    private(set) var lastDecodeAt: Duration?

    init(policy: SimulatedPartialPolicy = .init()) { self.policy = policy }

    mutating func reset() { self = SimulatedPartialTracker(policy: policy) }

    func shouldDecode(audioElapsed: Duration) -> Bool {
        policy.shouldDecode(audioElapsed: audioElapsed, lastDecodeAt: lastDecodeAt,
                            partialsEmitted: partialsEmitted)
    }

    /// Records one prefix decode; returns the text to publish as a partial,
    /// or nil when nothing new is stable enough to show.
    mutating func record(words: [String], audioElapsed: Duration) -> String? {
        partialsEmitted += 1
        lastDecodeAt = audioElapsed
        // Votes per position: same word as previous decode at same index gains a vote.
        var nextVotes: [Int] = []
        for (index, word) in words.enumerated() {
            if index < previousWords.count, previousWords[index] == word, index < votes.count {
                nextVotes.append(votes[index] + 1)
            } else {
                nextVotes.append(1)
            }
        }
        previousWords = words
        votes = nextVotes
        // Stable prefix: voted enough, outside the unstable tail, and extending
        // (never revising) what was already published as stable.
        let publishableCount = max(0, words.count - policy.unstableTailWords)
        var stableCount = stableWords.count
        while stableCount < publishableCount,
              votes[stableCount] >= policy.stabilityVotes,
              stableCount >= stableWords.count {
            stableCount += 1
        }
        // If the decoder revised a word inside the published stable prefix, keep
        // the published prefix (partials are display/steering only; final wins).
        let candidate = Array(words.prefix(stableCount))
        guard candidate.count > stableWords.count else { return nil }
        stableWords = candidate
        return candidate.joined(separator: " ")
    }
}
