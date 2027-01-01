import Foundation
import Testing
@testable import LumiereProviders
import LumiereCore

/// A clock the test moves by hand: `sleep` returns only when the test has advanced past the deadline.
private final class VirtualClock: @unchecked Sendable {
    private let lock = NSLock()
    private let origin = ContinuousClock.now
    private var offset: Duration = .zero
    private var waiters: [(deadline: ContinuousClock.Instant, continuation: CheckedContinuation<Void, Error>)] = []

    var now: ContinuousClock.Instant { lock.withLock { origin.advanced(by: offset) } }
    var sleeping: Int { lock.withLock { waiters.count } }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if origin.advanced(by: offset) >= deadline {
                    lock.unlock()
                    continuation.resume()
                } else {
                    waiters.append((deadline, continuation))
                    lock.unlock()
                }
            }
        } onCancel: {
            let cancelled = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
                let all = waiters.map(\.continuation)
                waiters.removeAll()
                return all
            }
            for continuation in cancelled { continuation.resume(throwing: CancellationError()) }
        }
    }

    func advance(by duration: Duration) {
        let due = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            offset += duration
            let current = origin.advanced(by: offset)
            let ready = waiters.filter { $0.deadline <= current }.map(\.continuation)
            waiters.removeAll { $0.deadline <= current }
            return ready
        }
        for continuation in due { continuation.resume() }
    }
}

private final class PingLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(host: String, at: Duration)] = []
    func add(_ host: String, _ at: Duration) { lock.withLock { items.append((host, at)) } }
    var hosts: [String] { lock.withLock { items.map(\.host) } }
    var times: [Duration] { lock.withLock { items.map(\.at) } }
}

@Suite("Connection keep-alive", .timeLimit(.minutes(2)))
struct ConnectionKeepAliveTests {
    private func make(_ clock: VirtualClock, _ log: PingLog, policy: KeepAlivePolicy = .standard) -> ConnectionKeepAlive {
        let start = clock.now
        return ConnectionKeepAlive(policy: policy, now: { clock.now }, sleep: { try await clock.sleep(until: $0) },
                                   ping: { endpoint in log.add(endpoint.host, start.duration(to: clock.now)); return true })
    }

    /// Lets the loop run until it sleeps again (or ends), without any real wait.
    private func settle(_ keepAlive: ConnectionKeepAlive, _ clock: VirtualClock) async {
        for _ in 0..<10_000 {
            if clock.sleeping > 0 { return }
            let running = await keepAlive.isRunning
            if !running { return }
            await Task.yield()
        }
    }

    @Test func nothingRunsBeforeAnyUse() async {
        let clock = VirtualClock()
        let log = PingLog()
        let keepAlive = make(clock, log)
        #expect(await keepAlive.isRunning == false)
        clock.advance(by: .seconds(600))
        #expect(log.hosts.isEmpty)
    }

    @Test func oneUseRenewsOnceThenEverythingStops() async {
        let clock = VirtualClock()
        let log = PingLog()
        let keepAlive = make(clock, log)
        await keepAlive.noteUse(host: "api.typesafe.ai", port: 443)
        await settle(keepAlive, clock)
        clock.advance(by: .seconds(89))
        await settle(keepAlive, clock)
        #expect(log.hosts.isEmpty)
        clock.advance(by: .seconds(1))
        await settle(keepAlive, clock)
        #expect(log.hosts == ["api.typesafe.ai"])
        #expect(log.times == [.seconds(90)])
        // The next one would come at 180 s, past the 120 s linger: the loop ends, idle means no task at all.
        #expect(await keepAlive.isRunning == false)
        clock.advance(by: .seconds(3_600))
        #expect(log.hosts.count == 1)
        #expect(await keepAlive.pings == 1)
    }

    @Test func useDuringTheLingerPushesItForward() async {
        let clock = VirtualClock()
        let log = PingLog()
        let keepAlive = make(clock, log)
        await keepAlive.noteUse(host: "api.quebragalho.dev", port: 443)
        await settle(keepAlive, clock)
        clock.advance(by: .seconds(60))
        await keepAlive.noteUse(host: "api.quebragalho.dev", port: 443)   // a planner round
        await settle(keepAlive, clock)
        clock.advance(by: .seconds(60))                                  // t=120: 60 s quiet, nothing due
        await settle(keepAlive, clock)
        #expect(log.hosts.isEmpty)
        clock.advance(by: .seconds(30))                                  // t=150: 90 s after the last use
        await settle(keepAlive, clock)
        #expect(log.times == [.seconds(150)])
        #expect(await keepAlive.isRunning == false)
    }

    @Test func eachHostIsKeptOnItsOwnSchedule() async {
        let clock = VirtualClock()
        let log = PingLog()
        let keepAlive = make(clock, log)
        await keepAlive.noteUse(host: "api.typesafe.ai", port: 443)
        await settle(keepAlive, clock)
        clock.advance(by: .seconds(30))
        await keepAlive.noteUse(host: "api.quebragalho.dev", port: 443)
        await settle(keepAlive, clock)
        clock.advance(by: .seconds(60))   // t=90
        await settle(keepAlive, clock)
        clock.advance(by: .seconds(30))   // t=120
        await settle(keepAlive, clock)
        #expect(log.hosts == ["api.typesafe.ai", "api.quebragalho.dev"])
        #expect(log.times == [.seconds(90), .seconds(120)])
        #expect(await keepAlive.isRunning == false)
    }

    @Test func aUseAfterItStoppedStartsAgain() async {
        let clock = VirtualClock()
        let log = PingLog()
        let keepAlive = make(clock, log)
        await keepAlive.noteUse(host: "api.typesafe.ai", port: 443)
        await settle(keepAlive, clock)
        clock.advance(by: .seconds(90))
        await settle(keepAlive, clock)
        #expect(await keepAlive.isRunning == false)
        clock.advance(by: .seconds(600))
        await keepAlive.noteUse(host: "api.typesafe.ai", port: 443)
        #expect(await keepAlive.isRunning == true)
        await settle(keepAlive, clock)
        clock.advance(by: .seconds(90))
        await settle(keepAlive, clock)
        #expect(log.hosts.count == 2)
    }

    @Test func lateWakeSuppressesExpiredRenewalButIncludesExactLingerBoundary() async throws {
        for (elapsed, expected): (Int, Int) in [(89, 0), (90, 1), (119, 1), (120, 1), (121, 0), (3600, 0)] {
            let clock = VirtualClock(), log = PingLog(), keepAlive = make(clock, log)
            await keepAlive.noteUse(host: "one.invalid", port: 443)
            await settle(keepAlive, clock)
            try #require(clock.sleeping == 1)
            clock.advance(by: .seconds(elapsed))
            await settle(keepAlive, clock)
            #expect(log.hosts.count == expected, "synthetic tick \(elapsed)")
            await keepAlive.stop()
        }
    }

    @Test func disposalIsFinalButNaturalExpiryIsNot() async {
        let clock = VirtualClock(), log = PingLog(), keepAlive = make(clock, log)
        // The last real request may have queued noteUse just before disposal.
        // Deliver stop first deterministically; no real timer or endpoint exists yet.
        await keepAlive.stop()
        // This is a queued use delivered after the transport was disposed.
        await keepAlive.noteUse(host: "one.invalid", port: 443)
        await settle(keepAlive, clock); clock.advance(by: .seconds(90)); await settle(keepAlive, clock)
        #expect(log.hosts.isEmpty && clock.sleeping == 0)
        #expect(await keepAlive.isRunning == false)
        await keepAlive.stop()
    }

    @Test func clockCanPassLingerWhileAnotherEndpointsPingAwaits() async throws {
        let clock = VirtualClock(), log = PingLog()
        let (entered, signal) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingOldest(1))
        actor Gate {
            private var waiter: CheckedContinuation<Void, Never>?
            func enter(_ name: String, _ signal: AsyncStream<String>.Continuation) async {
                await withCheckedContinuation { waiter in
                    self.waiter = waiter
                    signal.yield(name)
                }
            }
            func release() { waiter?.resume(); waiter = nil }
        }
        let gate = Gate(), origin = clock.now
        let ka = ConnectionKeepAlive(policy: .standard, now: { clock.now }, sleep: { try await clock.sleep(until: $0) },
            ping: { endpoint in
                log.add(endpoint.host, origin.duration(to: clock.now))
                if log.hosts.count == 1 { await gate.enter(endpoint.host, signal) }
                return true
            })
        await ka.noteUse(host: "one.invalid", port: 443); await ka.noteUse(host: "two.invalid", port: 443)
        await settle(ka, clock)
        try #require(clock.sleeping == 1)
        clock.advance(by: .seconds(90))
        var it = entered.makeAsyncIterator()
        let received = await it.next()
        let admitted = try #require(received)
        // One renewal was legitimately admitted. The other expires while the first is waiting.
        clock.advance(by: .seconds(31))
        await gate.release(); signal.finish()
        await settle(ka, clock)
        #expect(log.hosts == [admitted])
        #expect(await ka.isRunning == false)
        await ka.stop()
    }

    @Test func stopCancelsAtOnce() async {
        let clock = VirtualClock()
        let log = PingLog()
        let keepAlive = make(clock, log)
        await keepAlive.noteUse(host: "api.typesafe.ai", port: 443)
        await settle(keepAlive, clock)
        await keepAlive.stop()
        clock.advance(by: .seconds(600))
        #expect(log.hosts.isEmpty)
        #expect(await keepAlive.isRunning == false)
    }

    @Test func theStandardPolicyRenewsBeforeTheMeasuredIdleClose() {
        // Measured 20/12/2026: reused after 115 s idle, closed by 120 s, on all four hosts.
        #expect(KeepAlivePolicy.standard.interval < .seconds(115))
        #expect(KeepAlivePolicy.standard.linger == .seconds(120))
    }

    @Test func renewalDelayBacksOffAndStops() {
        let policy = KeepAlivePolicy(interval: .seconds(10), linger: .seconds(120),
                                     maxConsecutiveFailures: 3, failureBackoffMultiplier: 2)
        #expect(policy.renewalDelay(consecutiveFailures: 0) == .seconds(10))
        #expect(policy.renewalDelay(consecutiveFailures: 1) == .seconds(20))
        #expect(policy.renewalDelay(consecutiveFailures: 2) == .seconds(40))
        #expect(policy.renewalDelay(consecutiveFailures: 3) == nil)
        // Backoff never extends past linger; junk inputs are sanitised.
        let capped = KeepAlivePolicy(interval: .seconds(90), linger: .seconds(120),
                                     maxConsecutiveFailures: 0, failureBackoffMultiplier: .nan)
        #expect(capped.maxConsecutiveFailures == 1)
        #expect(capped.failureBackoffMultiplier == 1)
        #expect(capped.renewalDelay(consecutiveFailures: 0) == .seconds(90))
    }

    @Test func failedRenewalsBackOffThenIdleStop() async {
        let clock = VirtualClock(), log = PingLog(), start = clock.now
        let policy = KeepAlivePolicy(interval: .seconds(10), linger: .seconds(600),
                                     maxConsecutiveFailures: 3, failureBackoffMultiplier: 2)
        let ka = ConnectionKeepAlive(policy: policy, now: { clock.now },
            sleep: { try await clock.sleep(until: $0) },
            ping: { endpoint in log.add(endpoint.host, start.duration(to: clock.now)); return false })
        await ka.noteUse(host: "dead.invalid", port: 443)
        await settle(ka, clock)
        clock.advance(by: .seconds(10)); await settle(ka, clock)   // fail 1 at 10
        clock.advance(by: .seconds(19)); await settle(ka, clock)
        #expect(log.times == [.seconds(10)])
        clock.advance(by: .seconds(1)); await settle(ka, clock)    // fail 2 at 30 (20 backoff)
        clock.advance(by: .seconds(40)); await settle(ka, clock)   // fail 3 at 70 (40 backoff)
        #expect(log.times == [.seconds(10), .seconds(30), .seconds(70)])
        #expect(await ka.isRunning == false)                       // budget spent: idle stop
        clock.advance(by: .seconds(3_600)); await settle(ka, clock)
        #expect(log.hosts.count == 3)
    }

    @Test func revokedSessionOrConstrainedEnvironmentSendsNoHead() async {
        for env in [KeepAliveEnvironment(sessionActive: false),
                    KeepAliveEnvironment(batteryConstrained: true),
                    KeepAliveEnvironment(thermalConstrained: true)] {
            let clock = VirtualClock(), log = PingLog(), start = clock.now
            let ka = ConnectionKeepAlive(policy: .standard, now: { clock.now },
                sleep: { try await clock.sleep(until: $0) },
                ping: { endpoint in log.add(endpoint.host, start.duration(to: clock.now)); return true },
                environment: { env })
            await ka.noteUse(host: "api.invalid", port: 443)
            await settle(ka, clock)
            clock.advance(by: .seconds(90)); await settle(ka, clock)
            #expect(log.hosts.isEmpty)
            #expect(await ka.isRunning == false)
        }
    }

    @Test func theTransportCanRunWithoutKeepAlive() {
        #expect(URLSessionTransport(keepAlive: nil).keepAlive == nil)
        #expect(URLSessionTransport().keepAlive?.policy == .standard)
    }
}

/// The decision providers' warm-up only opens the connection; it never asks a (paid) question.
@Suite("Decision warm-up without a call", .timeLimit(.minutes(2)))
struct DecisionWarmUpTests {
    private final class Recorder: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var warmed: [String] = []
        private(set) var sent = 0
        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            lock.withLock { sent += 1 }
            throw LumiereError.network("not expected")
        }
        func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
            lock.withLock { sent += 1 }
            return AsyncThrowingStream { $0.finish() }
        }
        func warmUp(host: String, port: Int) async { lock.withLock { warmed.append("\(host):\(port)") } }
    }

    @Test func jevWarmUpIsAKeylessConnectionOnly() async {
        let transport = Recorder()
        let jev = JevDecisionProvider(configuration: .init(apiKey: Secret("ts-testkey-123456789")), transport: transport)
        await jev.warmUp()
        #expect(transport.warmed == ["api.typesafe.ai:443"])
        #expect(transport.sent == 0)
    }

    @Test func geminiDecisionWarmUpIsAKeylessConnectionOnly() async {
        let transport = Recorder()
        let gemini = GeminiDecisionProvider(transport: transport)
        await gemini.warmUp()
        #expect(transport.warmed.count == 1)
        #expect(transport.sent == 0)
    }

    @Test func theSameDecisionRequestIsTheSameBytes() throws {
        let questions: [String: DecisionQuestion] = [
            "target": DecisionQuestion(instructions: "Which element?", kind: .choice(options: [
                ChoiceOption(key: "e1", label: "Voltar"), ChoiceOption(key: "e2", label: "Avançar"),
                ChoiceOption(key: "e3", label: "Nova aba"),
            ], allowNone: true)),
            "addressed": DecisionQuestion(instructions: "Is it for the agent?", kind: .noul),
        ]
        let request = DecisionRequest(evidence: [NamedEvidence(key: "state", value: .text("pedido"))], questions: questions)
        let configuration = JevDecisionProvider.Configuration(apiKey: Secret("ts-testkey-123456789"))
        let first = try JevDecisionProvider.makeHTTPRequest(for: request, model: "jev-1.16.0", configuration: configuration)
        for _ in 0..<5 {
            let again = try JevDecisionProvider.makeHTTPRequest(for: request, model: "jev-1.16.0", configuration: configuration)
            #expect(again.body == first.body)
        }
        // The fixed questions come before the request-dependent state in the body.
        let firstBody = try #require(first.body)
        let text = String(decoding: firstBody, as: UTF8.self)
        let questionsAt = try #require(text.range(of: "\"questions\""))
        let stateAt = try #require(text.range(of: "\"state\""))
        #expect(questionsAt.lowerBound < stateAt.lowerBound)
    }
}
