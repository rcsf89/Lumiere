import Foundation

/// Cumulative ceilings for one interactive SSE response, independent of how fast
/// the consumer reads. They are intentionally large relative to the existing
/// 8 MiB SSE line/event bound, but finite. They are not a model token limit, a
/// per-queue estimate or adaptive backpressure, and do not bound OS/JSON overhead.
/// Count even empty callbacks and ignored SSE data so those cannot evade the ceiling.
struct ResponseStreamingLimits: Sendable {
    let wireBytes: Int
    let chunks: Int
    let frames: Int
    let framesPerFeed: Int
    let outputEvents: Int

    init(wireBytes: Int = 64 * 1024 * 1024, chunks: Int = 65_536,
         frames: Int = 65_536, framesPerFeed: Int = 4_096, outputEvents: Int = 65_536) {
        // An invalid injected limit is a closed budget, not a process trap
        // or a silently larger allowance. The first callback fails explicitly.
        let valid = wireBytes > 0 && chunks > 0 && frames > 0 && framesPerFeed > 0 && outputEvents > 0
        self.wireBytes = valid ? wireBytes : 0
        self.chunks = valid ? chunks : 0
        self.frames = valid ? frames : 0
        self.framesPerFeed = valid ? framesPerFeed : 0
        self.outputEvents = valid ? outputEvents : 0
    }

    static let standard = Self()
}

/// Avoid dropping old or new queued events: admit a whole unit or fail the
/// response explicitly before publishing it. Counters only go down.
struct ResponseStreamingBudget: Sendable {
    private var bytesRemaining: Int
    private var chunksRemaining: Int
    private var framesRemaining: Int
    private let framesPerFeed: Int
    private var outputEventsRemaining: Int

    init(_ limits: ResponseStreamingLimits) {
        bytesRemaining = limits.wireBytes
        chunksRemaining = limits.chunks
        framesRemaining = limits.frames
        framesPerFeed = limits.framesPerFeed
        outputEventsRemaining = limits.outputEvents
    }

    var nextFeedMaximum: Int { min(framesRemaining, framesPerFeed) }

    mutating func consumeChunk(bytes: Int) throws {
        guard bytes >= 0, bytes <= bytesRemaining, chunksRemaining > 0 else { throw Self.exceeded }
        bytesRemaining -= bytes
        chunksRemaining -= 1
    }

    mutating func consumeFrames(_ count: Int) throws {
        guard count >= 0, count <= framesRemaining else { throw Self.exceeded }
        framesRemaining -= count
    }

    mutating func consumeOutputEvents(_ count: Int) throws {
        guard count >= 0, count <= outputEventsRemaining else { throw Self.exceeded }
        outputEventsRemaining -= count
    }

    static var exceeded: GenerationCutOff { GenerationCutOff(cause: .responseCapacityExceeded) }
}
