import Foundation
import LumiereCore
import LumierePlatform

/// Pure timing/stability policy for waiting until an element appears and stops changing.
///
/// The policy knows nothing about readers or clocks: callers feed it one observation per poll
/// (a stability signature, or nil when nothing matched) plus the elapsed time, and it answers
/// whether to keep waiting, how long to sleep before the next poll, or that the wait is over.
/// Invalid inputs are sanitised rather than trusted: a non-positive timeout means "poll once",
/// intervals are clamped to at least 1 ms, the backoff multiplier to at least 1 (never faster
/// than the previous poll), and `stablePolls` to at least 1.
public struct WaitForElementPolicy: Hashable, Sendable {
    public var timeout: Duration
    public var initialInterval: Duration
    public var maximumInterval: Duration
    public var backoffMultiplier: Double
    /// Consecutive polls that must show the same matched signature before the wait succeeds.
    /// 1 means "present once is enough"; higher values wait out animations/reflows.
    public var stablePolls: Int

    public init(
        timeout: Duration = .seconds(5),
        initialInterval: Duration = .milliseconds(50),
        maximumInterval: Duration = .milliseconds(500),
        backoffMultiplier: Double = 1.6,
        stablePolls: Int = 2
    ) {
        self.timeout = max(timeout, .zero)
        self.initialInterval = max(initialInterval, .milliseconds(1))
        self.maximumInterval = max(maximumInterval, self.initialInterval)
        self.backoffMultiplier = backoffMultiplier.isFinite ? max(backoffMultiplier, 1) : 1
        self.stablePolls = max(stablePolls, 1)
    }

    /// Sleep before poll `pollIndex + 1` (poll 0 is immediate): exponential backoff, capped.
    public func interval(afterPoll pollIndex: Int) -> Duration {
        let steps = max(pollIndex, 0)
        let scaled = Double(initialInterval.components.seconds) * 1_000
            + Double(initialInterval.components.attoseconds) / 1e15
        let grown = scaled * pow(backoffMultiplier, Double(steps))
        let capped = min(grown, Double(maximumInterval.components.seconds) * 1_000
            + Double(maximumInterval.components.attoseconds) / 1e15)
        return .milliseconds(Int64(capped.rounded()))
    }

    /// The full sleep schedule for a wait that never matches: sleeps between polls, trimmed so
    /// the last poll lands exactly on the deadline instead of overshooting it.
    public func sleepSchedule() -> [Duration] {
        var sleeps: [Duration] = []
        var elapsed = Duration.zero
        var poll = 0
        while elapsed < timeout {
            let sleep = min(interval(afterPoll: poll), timeout - elapsed)
            sleeps.append(sleep)
            elapsed += sleep
            poll += 1
        }
        return sleeps
    }
}

/// What one poll decided.
public enum WaitForElementDecision: Hashable, Sendable {
    /// Matched with a stable signature for the required number of consecutive polls.
    case found
    /// Keep waiting; sleep this long before the next poll (never past the deadline).
    case `continue`(sleep: Duration)
    /// Deadline reached without a stable match.
    case timedOut
    /// The caller cancelled; no further polls may be made.
    case cancelled
}

/// Stateful tracker for one wait. Feed each poll's signature (nil = no match) and elapsed time.
public struct WaitForElementTracker<Signature: Hashable & Sendable>: Sendable {
    public let policy: WaitForElementPolicy
    public private(set) var polls = 0
    public private(set) var consecutiveStable = 0
    private var lastSignature: Signature?
    private var terminal: WaitForElementDecision?

    public init(policy: WaitForElementPolicy) { self.policy = policy }

    public mutating func observe(signature: Signature?, elapsed: Duration, cancelled: Bool = false) -> WaitForElementDecision {
        if let terminal { return terminal }
        if cancelled { terminal = .cancelled; return .cancelled }
        polls += 1
        if let signature {
            consecutiveStable = signature == lastSignature ? consecutiveStable + 1 : 1
            lastSignature = signature
            if consecutiveStable >= policy.stablePolls { terminal = .found; return .found }
        } else {
            consecutiveStable = 0
            lastSignature = nil
        }
        let remaining = policy.timeout - elapsed
        guard remaining > .zero else { terminal = .timedOut; return .timedOut }
        return .continue(sleep: min(policy.interval(afterPoll: polls - 1), remaining))
    }
}

/// Outcome of `waitForElement`: the element and snapshot of the deciding poll, or why not.
public enum WaitForElementOutcome: Sendable {
    case found(element: ScreenElement, snapshot: AccessibilitySnapshot, polls: Int)
    case timedOut(polls: Int, lastSnapshot: AccessibilitySnapshot?)
}

/// Stability signature of a matched element across snapshots. Deliberately never the snapshot
/// `id`: short IDs (`e1`, `e2`, …) are reassigned every snapshot, so comparing them would call
/// two different controls "the same" and one control "changed". Native identity is used when
/// the reader supplied an unambiguous one; otherwise the visible traits must all agree.
struct WaitForElementSignature: Hashable, Sendable {
    var nativeID: String?
    var role: ElementRole
    var rawRole: String
    var title: String?
    var label: String?
    var value: String?
    var frame: Rect?
    var isEnabled: Bool
    var isFocused: Bool
    var isSelected: Bool

    init(_ element: ScreenElement) {
        nativeID = element.nativeID?.rawValue
        role = element.role
        if nativeID != nil {
            // Native identity decides: trait churn (a moving frame, a value
            // updating, focus arriving) must not reset stability for the
            // same control. Role stays as a sanity fence against ID reuse.
            rawRole = ""
            title = nil; label = nil; value = nil; frame = nil
            isEnabled = true; isFocused = false; isSelected = false
        } else {
            rawRole = element.rawRole
            title = element.title
            label = element.label
            value = element.value
            frame = element.frame
            isEnabled = element.isEnabled
            isFocused = element.isFocused
            isSelected = element.isSelected
        }
    }
}

/// Poll `reader.snapshot(query)` until an element matching `predicate` is present with the same
/// signature for `policy.stablePolls` consecutive polls, the deadline passes, or the task is
/// cancelled (throws `CancellationError`, including mid-sleep). The first poll is immediate and
/// the last lands on the deadline. Snapshot errors propagate: a reader that cannot read is not
/// evidence the element is absent. When several elements match, the first in snapshot order is
/// the candidate; its signature alone must stay stable.
public func waitForElement(
    reader: any AccessibilityReader,
    query: AccessibilityQuery,
    policy: WaitForElementPolicy = WaitForElementPolicy(),
    predicate: @Sendable (ScreenElement) -> Bool
) async throws -> WaitForElementOutcome {
    try await waitForElement(reader: reader, query: query, policy: policy,
                             clock: ContinuousObservationClock(), predicate: predicate)
}

func waitForElement(
    reader: any AccessibilityReader,
    query: AccessibilityQuery,
    policy: WaitForElementPolicy,
    clock: any ObservationClock,
    predicate: @Sendable (ScreenElement) -> Bool
) async throws -> WaitForElementOutcome {
    var tracker = WaitForElementTracker<WaitForElementSignature>(policy: policy)
    let started = clock.now
    var lastSnapshot: AccessibilitySnapshot?
    while true {
        try Task.checkCancellation()
        let snapshot = try await reader.snapshot(query)
        lastSnapshot = snapshot
        let match = snapshot.elements.first(where: predicate)
        let elapsed = started.duration(to: clock.now)
        switch tracker.observe(signature: match.map(WaitForElementSignature.init),
                               elapsed: elapsed, cancelled: Task.isCancelled) {
        case .found:
            // observe only returns found after a non-nil signature, so match exists.
            return .found(element: match!, snapshot: snapshot, polls: tracker.polls)
        case .continue(let sleep):
            try await clock.sleep(for: sleep)
        case .timedOut:
            return .timedOut(polls: tracker.polls, lastSnapshot: lastSnapshot)
        case .cancelled:
            throw CancellationError()
        }
    }
}
