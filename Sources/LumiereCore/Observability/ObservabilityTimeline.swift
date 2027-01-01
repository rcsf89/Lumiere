import Foundation

/// Kinds of events on the observability timeline. Raw values are stable for export.
public enum TimelineEventKind: String, CaseIterable, Hashable, Codable, Sendable {
    case sessionStarted = "session.started"
    case sessionEnded = "session.ended"
    case turnStarted = "turn.started"
    case turnEnded = "turn.ended"
    case stateChanged = "state.changed"
    case transcriptPartial = "transcript.partial"
    case transcriptFinal = "transcript.final"
    case stepProposed = "step.proposed"
    case stepStarted = "step.started"
    case stepFinished = "step.finished"
    case confirmationRequested = "confirmation.requested"
    case confirmationResolved = "confirmation.resolved"
    case interrupted = "session.interrupted"
    case assistantSpeech = "assistant.speech"
    case failure = "failure"
    case note = "note"
}

/// One redacted timeline event. `monotonicNanos` is nanoseconds on a monotonic
/// clock (never wall time), clamped by the buffer to be non-decreasing, so
/// ordering and durations survive wall-clock adjustments. `wallTime` is kept
/// only for human correlation and may go backwards.
public struct TimelineEvent: Hashable, Codable, Sendable {
    public var sequence: UInt64
    public var monotonicNanos: UInt64
    public var wallTime: Date
    public var kind: TimelineEventKind
    /// Short redacted label; never raw user text (callers pass lengths/kinds).
    public var label: String
    /// Redacted, size-capped fields. Sensitive keys are always `<redacted>`.
    public var fields: [String: String]

    public init(sequence: UInt64, monotonicNanos: UInt64, wallTime: Date,
                kind: TimelineEventKind, label: String, fields: [String: String]) {
        self.sequence = sequence
        self.monotonicNanos = monotonicNanos
        self.wallTime = wallTime
        self.kind = kind
        self.label = label
        self.fields = fields
    }
}

/// Redaction + size caps applied to every timeline label/field before storage,
/// so an export can never carry a secret a caller passed by mistake.
public enum TimelineRedaction {
    public static let maxLabelCharacters = 200
    public static let maxFields = 16
    public static let maxKeyCharacters = 64
    public static let maxValueCharacters = 256

    private static let sensitiveFragments = [
        "password", "passwd", "pwd", "secret", "token", "api_key", "apikey",
        "authorization", "auth", "cookie", "bearer", "credential", "private",
        "nif", "iban", "card", "pin",
    ]

    public static func isSensitiveKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return sensitiveFragments.contains { lowered.contains($0) }
    }

    /// One sanitize pipeline for every stored string. The credential-
    /// assignment mask runs before the shape redactor: a free-text
    /// assignment ("a senha é cavalo correcto") has no secret shape
    /// for `redact` to catch, and masking the whole field first is
    /// the only way the multiword value cannot leak word by word.
    private static func sanitizeText(_ text: String, limit: Int) -> String {
        truncate(
            Redactor.redact(Redactor.maskCredentialAssignment(
                Redactor.withoutDiagnosticWebURL(text))),
            limit)
    }

    public static func sanitizeLabel(_ label: String) -> String {
        sanitizeText(label, limit: maxLabelCharacters)
    }

    public static func sanitizeFields(_ fields: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        // Deterministic: sort keys so the cap drops the same fields every time.
        for key in fields.keys.sorted().prefix(maxFields) {
            // Keys go through the same pipeline: a key can itself
            // carry an assignment ("password=hunter2") or a URL.
            let safeKey = sanitizeText(key, limit: maxKeyCharacters)
            guard !safeKey.isEmpty, result[safeKey] == nil else { continue }
            if isSensitiveKey(key) {
                result[safeKey] = "<redacted>"
            } else {
                let value = fields[key] ?? ""
                result[safeKey] = sanitizeText(value, limit: maxValueCharacters)
            }
        }
        return result
    }

    private static func truncate(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit)) + "…"
    }
}

/// Bounded ring buffer of timeline events. Oldest events are evicted past
/// `capacity`; `droppedCount` records how many, and sequence numbers keep
/// increasing so gaps in an export are visible rather than silent.
public struct TimelineBuffer: Sendable {
    public static let defaultCapacity = 1_000

    public let capacity: Int
    public private(set) var droppedCount: UInt64 = 0
    private var storage: [TimelineEvent] = []
    private var nextSequence: UInt64 = 0
    private var lastMonotonicNanos: UInt64 = 0

    public init(capacity: Int = TimelineBuffer.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    public var count: Int { storage.count }
    public var events: [TimelineEvent] { storage }
    public var isEmpty: Bool { storage.isEmpty }

    @discardableResult
    public mutating func append(
        kind: TimelineEventKind,
        label: String,
        fields: [String: String] = [:],
        monotonicNanos: UInt64,
        wallTime: Date = Date()
    ) -> TimelineEvent {
        // Monotonic guarantee even if a caller's clock source misbehaves.
        let clamped = max(monotonicNanos, lastMonotonicNanos)
        lastMonotonicNanos = clamped
        let event = TimelineEvent(
            sequence: nextSequence, monotonicNanos: clamped, wallTime: wallTime,
            kind: kind, label: TimelineRedaction.sanitizeLabel(label),
            fields: TimelineRedaction.sanitizeFields(fields))
        nextSequence &+= 1
        storage.append(event)
        if storage.count > capacity {
            let excess = storage.count - capacity
            storage.removeFirst(excess)
            droppedCount &+= UInt64(excess)
        }
        return event
    }

    /// Drops retained events only. Sequence numbers, the dropped
    /// count and the monotonic floor deliberately survive: they are
    /// lifetime counters, so an export taken after a clear can never
    /// be confused with (or silently spliced onto) one taken before
    /// it, and ordering stays non-decreasing across the clear.
    public mutating func clear() {
        storage.removeAll()
    }

    /// Events of one kind, oldest first.
    public func events(ofKind kind: TimelineEventKind) -> [TimelineEvent] {
        storage.filter { $0.kind == kind }
    }

    /// Span between first and last retained event, in seconds (monotonic).
    public var retainedSpanSeconds: Double {
        guard let first = storage.first, let last = storage.last else { return 0 }
        return Double(last.monotonicNanos - first.monotonicNanos) / 1_000_000_000
    }

    /// Stable JSON export: sorted keys, ISO-8601 wall times, explicit drop count.
    public func exportJSON() throws -> Data {
        struct Export: Codable {
            var version: Int
            var capacity: Int
            var droppedCount: UInt64
            var events: [TimelineEvent]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(Export(
            version: 1, capacity: capacity, droppedCount: droppedCount, events: storage))
    }
}

/// Actor wrapper stamping events from a monotonic clock. The clock is
/// injectable for tests; the default is `ContinuousClock` since creation.
public actor TimelineRecorder {
    private var buffer: TimelineBuffer
    private let monotonicNanos: @Sendable () -> UInt64
    private let wallTime: @Sendable () -> Date

    public init(
        capacity: Int = TimelineBuffer.defaultCapacity,
        monotonicNanos: (@Sendable () -> UInt64)? = nil,
        wallTime: @escaping @Sendable () -> Date = { Date() }
    ) {
        buffer = TimelineBuffer(capacity: capacity)
        if let monotonicNanos {
            self.monotonicNanos = monotonicNanos
        } else {
            let start = ContinuousClock.now
            self.monotonicNanos = {
                let elapsed = start.duration(to: ContinuousClock.now)
                let (seconds, attoseconds) = elapsed.components
                let nanos = seconds.multipliedReportingOverflow(by: 1_000_000_000)
                guard !nanos.overflow, seconds >= 0 else { return UInt64.max }
                return UInt64(nanos.partialValue) &+ UInt64(attoseconds / 1_000_000_000)
            }
        }
        self.wallTime = wallTime
    }

    @discardableResult
    public func record(
        _ kind: TimelineEventKind, label: String, fields: [String: String] = [:]
    ) -> TimelineEvent {
        buffer.append(kind: kind, label: label, fields: fields,
                      monotonicNanos: monotonicNanos(), wallTime: wallTime())
    }

    public func snapshot() -> [TimelineEvent] { buffer.events }
    public func droppedCount() -> UInt64 { buffer.droppedCount }
    public func exportJSON() throws -> Data { try buffer.exportJSON() }
    public func clear() { buffer.clear() }
}

public extension TimelineEventKind {
    /// Mapping from the agent loop's event stream; payloads are summarised by
    /// the caller into redacted labels, never copied raw.
    init(agentEvent: AgentEvent) {
        switch agentEvent {
        case .stateChanged: self = .stateChanged
        case .transcript(let transcript):
            self = transcript.isFinal ? .transcriptFinal : .transcriptPartial
        case .stepProposed: self = .stepProposed
        case .stepFinished: self = .stepFinished
        case .confirmationRequested: self = .confirmationRequested
        case .interrupted: self = .interrupted
        case .assistantSpeech: self = .assistantSpeech
        case .failure: self = .failure
        }
    }
}
