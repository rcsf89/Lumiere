import Foundation

/// All identifiers in the public report are fixed here. This API has no fields for
/// screen pixels, utterances, model replies, window or app names, or wall-clock time.
public enum SessionLatencyMetric: String, Sendable, CaseIterable, Hashable {
    case inputToInitialRouterImage
    case inputToRoute
    case inputToFirstPlannerPreview
    case inputToReplySubmission
    case inputToActionDispatch
    case inputToLocalEffectReceipt
    case interruptEntryToGenerationFence
}

public struct SessionLatencyPercentiles: Equatable, Sendable, Encodable {
    public let observed: Int
    public let notObserved: Int
    /// Nearest-rank percentiles. nil means no observation, never "zero milliseconds".
    public let p50Milliseconds: Double?
    public let p95Milliseconds: Double?
}

/// In-memory rolling aggregate. Contains no per-turn, persistent or cross-session identifier.
public struct SessionLatencySnapshot: Equatable, Sendable, Encodable {
    public let retainedTurns: Int
    public let capacity: Int
    public let metrics: [String: SessionLatencyPercentiles]
}

/// Actor-confined by SessionCoordinator; no locks, actor hops, I/O or API calls
/// occur in a recorded stage. Sort only on explicit snapshot, never on a turn.
struct SessionLatencyWindow: Sendable {
    private struct Sample: Sendable {
        // A fixed numeric sample (one Double per metric). Missing observations
        // use an internal negative sentinel; public reports still have nil percentiles.
        // No per-turn Dictionary/heap allocation or hash work is needed.
        private var image = -1.0
        private var route = -1.0
        private var preview = -1.0
        private var reply = -1.0
        private var dispatch = -1.0
        private var effect = -1.0
        private var stop = -1.0

        subscript(metric: SessionLatencyMetric) -> Double? {
            get {
                let value = switch metric {
                case .inputToInitialRouterImage: image
                case .inputToRoute: route
                case .inputToFirstPlannerPreview: preview
                case .inputToReplySubmission: reply
                case .inputToActionDispatch: dispatch
                case .inputToLocalEffectReceipt: effect
                case .interruptEntryToGenerationFence: stop
                }
                return value < 0 ? nil : value
            }
            set {
                // All real durations admitted by store are finite and nonnegative.
                let value = newValue ?? -1
                switch metric {
                case .inputToInitialRouterImage: image = value
                case .inputToRoute: route = value
                case .inputToFirstPlannerPreview: preview = value
                case .inputToReplySubmission: reply = value
                case .inputToActionDispatch: dispatch = value
                case .inputToLocalEffectReceipt: effect = value
                case .interruptEntryToGenerationFence: stop = value
                }
            }
        }
    }
    private let capacity: Int
    private var samples: [Sample] = []
    private var next = 0
    private var active: (index: Int, generation: UInt64, started: ContinuousClock.Instant)?

    init(capacity: Int) { self.capacity = min(256, max(1, capacity)) }

    mutating func begin(generation: UInt64, at now: ContinuousClock.Instant) {
        let index = next
        if samples.count < capacity { samples.append(Sample()) }
        else { samples[index] = Sample() }
        next = (index + 1) % capacity
        active = (index, generation, now)
    }

    /// The autoclosure avoids even a clock read for duplicates, missing turns or stale generations.
    mutating func mark(_ metric: SessionLatencyMetric, generation: UInt64,
                       at now: @autoclosure () -> ContinuousClock.Instant = .now) {
        guard metric != .interruptEntryToGenerationFence, let active,
              active.generation == generation, samples[active.index][metric] == nil else { return }
        store(metric, index: active.index, duration: active.started.duration(to: now()))
    }

    mutating func interruptFenced(generation: UInt64, entered: ContinuousClock.Instant,
                                  fenced: ContinuousClock.Instant) {
        guard let active, active.generation == generation, entered >= active.started else { return }
        store(.interruptEntryToGenerationFence, index: active.index, duration: entered.duration(to: fenced))
        self.active = nil // a later native reply must not manufacture a post-stop observation
    }

    mutating func end(generation: UInt64) {
        if active?.generation == generation { active = nil }
    }

    private mutating func store(_ metric: SessionLatencyMetric, index: Int, duration: Duration) {
        guard duration >= .zero else { return }
        let parts = duration.components
        samples[index][metric] =
            Double(parts.seconds) * 1_000.0 + Double(parts.attoseconds) / 1.0e15
    }

    func snapshot() -> SessionLatencySnapshot {
        var metrics: [String: SessionLatencyPercentiles] = [:]
        for metric in SessionLatencyMetric.allCases {
            let sorted = samples.compactMap { $0[metric] }.sorted()
            func rank(_ percent: Int) -> Double? {
                guard !sorted.isEmpty else { return nil }
                return sorted[(sorted.count * percent + 99) / 100 - 1]
            }
            metrics[metric.rawValue] = .init(observed: sorted.count, notObserved: samples.count - sorted.count,
                p50Milliseconds: rank(50), p95Milliseconds: rank(95))
        }
        return .init(retainedTurns: samples.count, capacity: capacity, metrics: metrics)
    }
}

/// The GUI exposes only three operations on its existing coordinator. They never
/// create a session or change the execution/voice/capture configuration.
public enum SessionLatencyControl: Sendable, Equatable { case start, show, stop }
public enum SessionLatencyControlResult: Sendable, Equatable {
    case started, stopped, disabled, unavailable
    case report(SessionLatencySnapshot)
}

/// The desktop shell owns immutable admission, independent of the actor's idle
/// check. The implementation must synchronously check and carry out the numeric
/// operation under its admission fence; never queue or invoke it again.
public protocol SessionLatencyControlAdmission: Sendable {
    func performIfCurrent(_ operation: () -> SessionLatencyControlResult) -> SessionLatencyControlResult?
}
