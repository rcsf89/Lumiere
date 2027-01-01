import Foundation
import LumiereCore
import LumierePlatform

/// One post-action settlement wait. Completion state lives in the waiter itself so a timeout or
/// cancellation that wins before the continuation is attached cannot lose the resume.
final class SettleWaiter: @unchecked Sendable {
    let id: UUID
    var lastFrameReceptionSequence: UInt64?
    var baselineAccessibilityChangeAt: Date
    var lastUnstableFrameAt: ContinuousClock.Instant
    var settleVersion: UInt64 = 0

    private let lock = NSLock()
    private var continuation: CheckedContinuation<ObservationSettleEvidence, Never>?
    private var completion: ObservationSettleEvidence?
    // Access only while holding SettleSignalCenter.lock. At most one timer for the entire stable burst.
    var quietTask: Task<Void, Never>?
    var latestQuietRatio: Double?

    init(
        id: UUID,
        baselineFrameReceptionSequence: UInt64?,
        baselineAccessibilityChangeAt: Date,
        startedAt: ContinuousClock.Instant
    ) {
        self.id = id
        self.lastFrameReceptionSequence = baselineFrameReceptionSequence
        self.baselineAccessibilityChangeAt = baselineAccessibilityChangeAt
        self.lastUnstableFrameAt = startedAt
    }

    func attach(_ continuation: CheckedContinuation<ObservationSettleEvidence, Never>) {
        lock.lock()
        if let completion {
            lock.unlock()
            continuation.resume(returning: completion)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    @discardableResult
    func complete(evidence: ObservationSettleEvidence) -> Bool {
        lock.lock()
        guard completion == nil else {
            lock.unlock()
            return false
        }
        completion = evidence
        let attachedContinuation = continuation
        continuation = nil
        lock.unlock()
        attachedContinuation?.resume(returning: evidence)
        return true
    }
}

/// Thread-safe waiter registry for settlement signals arriving from independent screen and AX tasks.
final class SettleSignalCenter: @unchecked Sendable {
    private let lock = NSLock()
    private let clock: any ObservationClock
    private var waiters: [UUID: SettleWaiter] = [:]

    init(clock: any ObservationClock = ContinuousObservationClock()) {
        self.clock = clock
    }

    var waiterCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return waiters.count
    }

    var waiterVersions: [UInt64] {
        lock.lock()
        defer { lock.unlock() }
        return waiters.values.map(\.settleVersion).sorted()
    }

    func addWaiter(_ waiter: SettleWaiter) {
        lock.lock()
        waiters[waiter.id] = waiter
        lock.unlock()
    }

    // Removal under the registry lock elects exactly one winner. Cancel a sleeper and resume
    // a continuation only AFTER releasing the lock (cancellation handlers can run inline).
    @discardableResult
    func complete(_ waiter: SettleWaiter, evidence: ObservationSettleEvidence) -> Bool {
        lock.lock()
        guard waiters[waiter.id] === waiter else { lock.unlock(); return false }
        waiters.removeValue(forKey: waiter.id)
        let timer = waiter.quietTask
        waiter.quietTask = nil
        lock.unlock()
        timer?.cancel()
        return waiter.complete(evidence: evidence)
    }

    func handleFrame(_ frame: ScreenFrame, receptionSequence: UInt64, stableThreshold: Double, quietWindow: Duration) {
        let now = clock.now
        var completions: [(SettleWaiter, ObservationSettleEvidence)] = []
        var cancellations: [Task<Void, Never>] = []

        lock.lock()
        for (id, waiter) in waiters {
            if let last = waiter.lastFrameReceptionSequence, receptionSequence <= last { continue }
            waiter.lastFrameReceptionSequence = receptionSequence
            guard let ratio = frame.changeRatio, ratio.isFinite, (0...1).contains(ratio), ratio <= stableThreshold else {
                // Missing/invalid evidence also breaks a stable run. A timer from that run must
                // never fire later with the old ratio, even if cancellation loses a scheduling race.
                waiter.lastUnstableFrameAt = now
                waiter.settleVersion &+= 1
                waiter.latestQuietRatio = nil
                if let timer = waiter.quietTask {
                    cancellations.append(timer)
                    waiter.quietTask = nil
                }
                continue
            }
            waiter.latestQuietRatio = ratio
            let due = waiter.lastUnstableFrameAt.advanced(by: quietWindow)
            if now >= due {
                waiters.removeValue(forKey: id)
                if let timer = waiter.quietTask { cancellations.append(timer); waiter.quietTask = nil }
                completions.append((waiter, .frameDiff(changeRatio: ratio)))
            } else if waiter.quietTask == nil {
                let version = waiter.settleVersion
                waiter.quietTask = Task { [clock] in
                    do {
                        let remaining = clock.now.duration(to: due)
                        if remaining > .zero { try await clock.sleep(for: remaining) }
                        self.finishQuiet(waiter, version: version)
                    } catch { /* A newer frame, stop or deadline won. */ }
                }
            }
        }
        lock.unlock()

        for timer in cancellations { timer.cancel() }
        for (waiter, evidence) in completions { waiter.complete(evidence: evidence) }
    }

    private func finishQuiet(_ waiter: SettleWaiter, version: UInt64) {
        lock.lock()
        guard waiters[waiter.id] === waiter, waiter.settleVersion == version,
              let ratio = waiter.latestQuietRatio else { lock.unlock(); return }
        waiters.removeValue(forKey: waiter.id)
        waiter.quietTask = nil
        lock.unlock()
        waiter.complete(evidence: .frameDiff(changeRatio: ratio))
    }

    func handleAccessibilityChange(_ change: AccessibilityChange) {
        var completions: [(SettleWaiter, Task<Void, Never>?)] = []
        lock.lock()
        for (id, waiter) in waiters where change.at >= waiter.baselineAccessibilityChangeAt {
            waiters.removeValue(forKey: id)
            completions.append((waiter, waiter.quietTask))
            waiter.quietTask = nil
        }
        lock.unlock()
        for (waiter, timer) in completions {
            timer?.cancel()
            waiter.complete(evidence: .accessibilityChange(kind: change.kind))
        }
    }

    func completeAll(evidence: ObservationSettleEvidence) {
        lock.lock()
        let all = waiters.values.map { waiter in
            let timer = waiter.quietTask
            waiter.quietTask = nil
            return (waiter, timer)
        }
        waiters.removeAll()
        lock.unlock()
        for (waiter, timer) in all {
            timer?.cancel()
            waiter.complete(evidence: evidence)
        }
    }
}
