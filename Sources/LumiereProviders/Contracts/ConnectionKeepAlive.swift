import Foundation

/// How long the transport keeps a provider's connection open after the app used it.
///
/// Measured 20/12/2026: an idle connection to the Jev and
/// QuebraGalho hosts (HTTP/3), and to OpenAI and Anthropic (HTTP/2), is reused after 115 s and gone after 120 s.
/// A new one costs 20–90 ms (TCP/QUIC + TLS with the edge). So one HEAD 90 s after the last use keeps the
/// connection for about 3.5 minutes; past `linger` nothing is sent and nothing runs.
public struct KeepAlivePolicy: Sendable, Hashable {
    /// Quiet time on a connection before a HEAD renews it; below the 115 s an idle connection was seen to last.
    public var interval: Duration
    /// How long after the last real request (or the pill opening) the connection is still kept.
    public var linger: Duration
    /// Failed renewals in a row after which an endpoint is dropped (idle stop):
    /// a dead host must not be HEADed for the whole linger.
    public var maxConsecutiveFailures: Int
    /// Each consecutive failure multiplies the quiet interval by this (capped
    /// at `linger`, so backoff can only ever end renewal sooner, never extend it).
    public var failureBackoffMultiplier: Double
    /// Skip (and drop) renewal while the environment reports battery/thermal
    /// pressure. Session revocation always stops renewal regardless.
    public var suspendWhenConstrained: Bool

    public init(interval: Duration, linger: Duration, maxConsecutiveFailures: Int = 3,
                failureBackoffMultiplier: Double = 2, suspendWhenConstrained: Bool = true) {
        self.interval = interval
        self.linger = linger
        self.maxConsecutiveFailures = max(1, maxConsecutiveFailures)
        self.failureBackoffMultiplier = failureBackoffMultiplier.isFinite
            ? max(1, failureBackoffMultiplier) : 1
        self.suspendWhenConstrained = suspendWhenConstrained
    }

    /// Pure schedule: quiet time before the next renewal given the failure
    /// streak, or nil when renewal must stop (failure budget spent).
    public func renewalDelay(consecutiveFailures: Int) -> Duration? {
        guard interval > .zero, linger >= interval,
              consecutiveFailures < maxConsecutiveFailures else { return nil }
        var delay = interval
        for _ in 0..<max(0, consecutiveFailures) {
            delay = min(linger, delay * failureBackoffMultiplier)
        }
        return delay
    }

    /// While the person is using the app and for 2 minutes after.
    public static let standard = KeepAlivePolicy(interval: .seconds(90), linger: .seconds(120))
}

/// Guard-hook snapshot consulted immediately before each renewal HEAD.
/// The platform supplies it (Windows: session boundary still active, battery
/// saver / low battery, thermal pressure); the policy itself stays pure.
public struct KeepAliveEnvironment: Sendable, Hashable {
    /// False once the owning session was revoked/ended: no HEAD may leave.
    public var sessionActive: Bool
    public var batteryConstrained: Bool
    public var thermalConstrained: Bool
    public init(sessionActive: Bool = true, batteryConstrained: Bool = false,
                thermalConstrained: Bool = false) {
        self.sessionActive = sessionActive
        self.batteryConstrained = batteryConstrained
        self.thermalConstrained = thermalConstrained
    }
    public static let normal = KeepAliveEnvironment()
    public var constrained: Bool { batteryConstrained || thermalConstrained }
}

/// Renews the connections the app used, for a short while after their last use, then stops.
///
/// A real request or a warm-up is a *use*; the HEADs this sends are not, so the renewal ends by itself `linger`
/// after the last use. While nothing was used recently there is no task, no timer and no network.
actor ConnectionKeepAlive {
    struct Endpoint: Hashable, Sendable {
        var host: String
        var port: Int
    }

    private struct Activity {
        var lastUse: ContinuousClock.Instant
        var lastTraffic: ContinuousClock.Instant
        var consecutiveFailures = 0
    }

    nonisolated let policy: KeepAlivePolicy
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void
    private let ping: @Sendable (Endpoint) async -> Bool
    private let environment: @Sendable () -> KeepAliveEnvironment
    private var endpoints: [Endpoint: Activity] = [:]
    private var loop: Task<Void, Never>?
    private var closed = false
    private(set) var pings = 0

    init(
        policy: KeepAlivePolicy,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        sleep: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = { try await Task.sleep(until: $0, clock: .continuous) },
        ping: @escaping @Sendable (Endpoint) async -> Bool,
        environment: @escaping @Sendable () -> KeepAliveEnvironment = { .normal }
    ) {
        self.policy = policy
        self.now = now
        self.sleep = sleep
        self.ping = ping
        self.environment = environment
    }

    /// Whether a renewal is scheduled (false once every connection is past its linger).
    var isRunning: Bool { loop != nil }

    /// A request (or a warm-up) just went to `host`: keep its connection for `linger` from now.
    func noteUse(host: String, port: Int) {
        guard !closed, !host.isEmpty, policy.interval > .zero, policy.linger >= policy.interval else { return }
        let instant = now()
        endpoints[Endpoint(host: host, port: port)] = Activity(lastUse: instant, lastTraffic: instant)
        if loop == nil {
            loop = Task { await self.run() }
        }
    }

    /// When the next HEAD is due, or nil when no connection is still within its linger.
    private func nextPing() -> ContinuousClock.Instant? {
        var next: ContinuousClock.Instant?
        for (endpoint, activity) in endpoints {
            guard let delay = policy.renewalDelay(consecutiveFailures: activity.consecutiveFailures) else {
                endpoints[endpoint] = nil
                continue
            }
            let due = activity.lastTraffic.advanced(by: delay)
            guard due <= activity.lastUse.advanced(by: policy.linger) else {
                endpoints[endpoint] = nil
                continue
            }
            next = next.map { min($0, due) } ?? due
        }
        return next
    }

    private func run() async {
        while !closed, !Task.isCancelled, let next = nextPing() {
            do { try await sleep(next) } catch { break }
            // The clock may jump across linger during sleep (suspend/resume),
            // or while another endpoint's already-started renewal is awaiting I/O.
            // Re-read that endpoint's *current* activity immediately before each
            // attempted renewal; never replay overdue timers from a stale snapshot.
            for endpoint in Array(endpoints.keys) {
                guard !closed, !Task.isCancelled else { break }
                guard let activity = endpoints[endpoint] else { continue }
                let instant = now()
                guard instant <= activity.lastUse.advanced(by: policy.linger) else {
                    endpoints[endpoint] = nil
                    continue
                }
                guard let delay = policy.renewalDelay(consecutiveFailures: activity.consecutiveFailures),
                      activity.lastTraffic.advanced(by: delay) <= instant else { continue }
                // Guard hooks are read at the last moment: a session revoked
                // (or battery/thermal pressure) during sleep means no HEAD.
                let env = environment()
                guard env.sessionActive, !(policy.suspendWhenConstrained && env.constrained) else {
                    endpoints[endpoint] = nil
                    continue
                }
                let renewed = await ping(endpoint)
                pings += 1
                endpoints[endpoint]?.lastTraffic = now()
                endpoints[endpoint]?.consecutiveFailures = renewed ? 0 : activity.consecutiveFailures + 1
            }
        }
        // No suspension between the last check and here: a use that arrives later starts a new loop.
        loop = nil
    }

    /// Final close at transport disposal. A queued noteUse cannot reopen it.
    /// A ping admitted before close may already be in progress.
    func stop() {
        closed = true
        loop?.cancel()
        loop = nil
        endpoints.removeAll()
    }
}
