import Foundation
import Dispatch

/// Opt-in, bounded, in-memory timings of individual shared HTTP/SSE generator attempts.
/// No request identity, provider/model, endpoint, payload, error string or wall time is captured.
/// A new scope must be installed explicitly by a diagnostic caller. The application default is nil.
public final class ProviderAttemptMeasurements: @unchecked Sendable {
    @TaskLocal public static var current: ProviderAttemptMeasurements?

    public enum Outcome: UInt8, Codable, Equatable, Sendable {
        case finished = 1, failed = 2, cancelled = 3, cut = 4
    }

    /// Relative integer microseconds since the generator admitted this attempt. `nil` means unobserved, not zero.
    public struct Sample: Encodable, Equatable, Sendable {
        public fileprivate(set) var preparedUS: UInt64?
        public fileprivate(set) var resumeRequestedUS: UInt64?
        public fileprivate(set) var firstAcceptedHTTPBodyUS: UInt64?
        public fileprivate(set) var firstEnqueuedTextUS: UInt64?
        public fileprivate(set) var terminalUS: UInt64?
        public fileprivate(set) var outcome: Outcome?
    }

    /// Samples are in admission order, not completion order. Unfinished attempts remain visible.
    public struct Snapshot: Encodable, Equatable, Sendable {
        public let attempts: [Sample]
        public let omittedAttempts: UInt64
    }

    private struct Slot {
        let originNS: UInt64
        var sample = Sample()
        var boundTransport = false
    }
    private let lock = NSLock()
    private let capacity: Int
    private let nowNS: @Sendable () -> UInt64
    private var slots: [Slot] = []
    private var omitted: UInt64 = 0

    public convenience init(capacity: Int = 128) {
        self.init(capacity: capacity, nowNS: { DispatchTime.now().uptimeNanoseconds })
    }

    init(capacity: Int, nowNS: @escaping @Sendable () -> UInt64) {
        self.capacity = min(256, max(0, capacity))
        self.nowNS = nowNS
    }

    public func snapshot() -> Snapshot {
        lock.withLock { Snapshot(attempts: slots.map(\.sample), omittedAttempts: omitted) }
    }

    enum Stage { case prepared, resumeRequested, firstHTTPBody, firstEnqueuedText, end(Outcome) }

    /// Internal transport binding is present only while opening the one request for this generator attempt.
    struct Attempt: Sendable {
        @TaskLocal static var opening: Attempt?
        fileprivate let owner: ProviderAttemptMeasurements
        fileprivate let slot: Int
        /// A wrapper may synchronously forward the request or forward through Task {}.
        /// Never combine timing from two URLSession tasks under one generator attempt.
        func claimTransport() -> Attempt? { owner.claimTransport(slot: slot) ? self : nil }
        func mark(_ stage: Stage) { owner.mark(slot: slot, stage: stage) }
    }

    func begin() -> Attempt? {
        lock.withLock {
            guard slots.count < capacity else {
                if omitted < UInt64.max { omitted += 1 }
                return nil
            }
            let index = slots.count
            slots.append(Slot(originNS: nowNS()))
            return Attempt(owner: self, slot: index)
        }
    }

    private func claimTransport(slot: Int) -> Bool {
        lock.withLock {
            guard !slots[slot].boundTransport, slots[slot].sample.outcome == nil else { return false }
            slots[slot].boundTransport = true
            return true
        }
    }

    private func mark(slot: Int, stage: Stage) {
        lock.withLock {
            guard slots[slot].sample.outcome == nil else { return }
            let origin = slots[slot].originNS, stamp = nowNS()
            let us = stamp >= origin ? (stamp - origin) / 1_000 : 0
            switch stage {
            case .prepared: if slots[slot].sample.preparedUS == nil { slots[slot].sample.preparedUS = us }
            case .resumeRequested: if slots[slot].sample.resumeRequestedUS == nil { slots[slot].sample.resumeRequestedUS = us }
            case .firstHTTPBody: if slots[slot].sample.firstAcceptedHTTPBodyUS == nil { slots[slot].sample.firstAcceptedHTTPBodyUS = us }
            case .firstEnqueuedText: if slots[slot].sample.firstEnqueuedTextUS == nil { slots[slot].sample.firstEnqueuedTextUS = us }
            case let .end(outcome):
                slots[slot].sample.terminalUS = us
                slots[slot].sample.outcome = outcome
            }
        }
    }
}
