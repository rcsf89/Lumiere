import Foundation
import Testing
import LumiereCore
import LumiereTestSupport
@testable import LumiereProviders

@Suite("Bounded per-attempt SSE diagnostics")
struct ProviderAttemptMeasurementsTests {
    private static let endpoint = URL(string: "http://127.0.0.1:1234/synthetic-private-path")!
    private final class Ticks: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 10_000_000
        func now() -> UInt64 { lock.withLock { value += 1_000; return value } }
    }

    private static func run(_ transport: any HTTPTransport, url: URL = endpoint,
                            limits: ResponseStreamingLimits = .standard) -> AsyncThrowingStream<GenerationEvent, Error> {
        GeneratorSupport.runStream(providerName: "synthetic-private-provider", requiredTerminator: "[DONE]",
            buildRequest: { HTTPRequest(url: url, headers: ["Accept": "text/event-stream"]) },
            transport: transport, initialModel: "synthetic-private-model", limits: limits, processEvent: { event, state in
                switch event.data {
                case "[DONE]": return .init(events: [.finished(state.makeUsage())], isDone: true)
                case "empty": return .init(events: [.textDelta("")])
                default: return .init(events: [.textDelta(event.data)])
                }
            }, finalize: { _ in [] })
    }

    private static func consume(_ stream: AsyncThrowingStream<GenerationEvent, Error>) async throws -> [String] {
        var texts: [String] = []
        for try await event in stream {
            if case let .textDelta(text) = event { texts.append(text) }
        }
        return texts
    }

    @Test func snapshotsHaveNoAbsoluteClockIdentifiersOrContentAndAreSingleShot() throws {
        let ticks = Ticks(), collector = ProviderAttemptMeasurements(capacity: 3, nowNS: ticks.now)
        let a = try #require(collector.begin()), b = try #require(collector.begin())
        #expect(a.claimTransport() != nil && a.claimTransport() == nil)
        #expect(b.claimTransport() != nil)
        a.mark(.prepared); b.mark(.prepared)
        b.mark(.end(.cancelled)); a.mark(.resumeRequested); a.mark(.firstHTTPBody); a.mark(.firstEnqueuedText)
        let before = collector.snapshot()
        a.mark(.firstHTTPBody); a.mark(.firstEnqueuedText); a.mark(.end(.finished))
        b.mark(.firstEnqueuedText); b.mark(.end(.finished)); a.mark(.end(.failed))
        let after = collector.snapshot()
        #expect(before.attempts[0].terminalUS == nil)
        #expect(after.attempts[0].firstAcceptedHTTPBodyUS == before.attempts[0].firstAcceptedHTTPBodyUS)
        #expect(after.attempts[0].firstEnqueuedTextUS == before.attempts[0].firstEnqueuedTextUS)
        #expect(after.attempts[0].preparedUS == 2)
        #expect(after.attempts[1].preparedUS == 2)
        #expect(after.attempts[1].firstEnqueuedTextUS == nil)
        #expect(after.attempts.map(\.outcome) == [.finished, .cancelled])
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(after)) as? [String: Any])
        #expect(Set(json.keys) == ["attempts", "omittedAttempts"])
        let rows = try #require(json["attempts"] as? [[String: Any]])
        #expect(Set(rows[0].keys) == ["preparedUS", "resumeRequestedUS", "firstAcceptedHTTPBodyUS", "firstEnqueuedTextUS", "terminalUS", "outcome"])
        #expect(rows.allSatisfy { $0.values.allSatisfy { $0 is NSNumber } })
    }

    @Test func capacityBoundsIncompleteAndCompletedSlotsAndReportsOmissions() async {
        let zero = ProviderAttemptMeasurements(capacity: -1)
        #expect(zero.begin() == nil && zero.snapshot().omittedAttempts == 1)
        let capped = ProviderAttemptMeasurements(capacity: .max)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<300 { group.addTask { capped.begin()?.mark(.end(.finished)) } }
        }
        #expect(capped.snapshot().attempts.count == 256)
        #expect(capped.snapshot().omittedAttempts == 44)
    }

    @Test func omittedNestedAttemptCannotBorrowAnOuterTransportBinding() async throws {
        struct NoInheritedLane: HTTPTransport {
            func send(_ request: HTTPRequest) async throws -> HTTPResponse { throw LumiereError.invalidInput("fixture") }
            func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
                let inherited = ProviderAttemptMeasurements.Attempt.opening != nil
                return AsyncThrowingStream {
                    if inherited { $0.finish(throwing: LumiereError.invalidInput("stale diagnostic lane")); return }
                    $0.yield(Data("data: own\n\ndata: [DONE]\n\n".utf8))
                    $0.finish()
                }
            }
        }
        let collector = ProviderAttemptMeasurements(capacity: 1), outer = try #require(collector.begin())
        let stream = ProviderAttemptMeasurements.Attempt.$opening.withValue(outer) {
            ProviderAttemptMeasurements.$current.withValue(collector) { Self.run(NoInheritedLane()) }
        }
        #expect(try await Self.consume(stream) == ["own"])
        let snap = collector.snapshot()
        try #require(snap.attempts.count == 1 && snap.omittedAttempts == 1)
        #expect(snap.attempts[0].firstHTTPBodyAbsent && snap.attempts[0].firstEnqueuedTextUS == nil && snap.attempts[0].outcome == nil)
    }

    @Test func plainAndRichDataNeverInventTransportOrPreviewObservations() async throws {
        let collector = ProviderAttemptMeasurements(), fake = ScriptedSSEHTTPTransport(steps: [
            .text(": ignored heartbeat\n\ndata: empty\n\ndata: private-answer\n\ndata: [DONE]\n\n")
        ])
        // A generator constructs its reader task inside the scope; observation stays with this stream after the scope exits.
        let one = ProviderAttemptMeasurements.$current.withValue(collector) { Self.run(fake) }
        #expect(try await Self.consume(one) == ["", "private-answer"])
        fake.setSteps([.text("data: tool\n\ndata: end\n\n")])
        let rich: AsyncThrowingStream<RichGenerationEvent, Error> = ProviderAttemptMeasurements.$current.withValue(collector) {
            GeneratorSupport.runStream(providerName: "synthetic-private-provider", buildRequest: { HTTPRequest(url: Self.endpoint) },
                transport: fake, initialModel: "synthetic-private-model", processEvent: { event, state in
                    if event.data == "end" { return .init(events: [.finished(state.makeUsage())], isDone: true) }
                    return .init(events: [.toolCallDelta(.init(index: 0, argumentsDelta: "synthetic-private-arg"))])
                }, finalize: { _ in [] })
        }
        var richCount = 0
        for try await _ in rich { richCount += 1 }
        #expect(richCount == 2)
        let samples = collector.snapshot().attempts
        try #require(samples.count == 2)
        #expect(samples.allSatisfy { $0.preparedUS != nil && $0.outcome == .finished })
        #expect(samples.allSatisfy { $0.firstAcceptedHTTPBodyUS == nil && $0.resumeRequestedUS == nil })
        #expect(samples[0].firstEnqueuedTextUS != nil && samples[1].firstEnqueuedTextUS == nil)
        let serialized = String(decoding: try JSONEncoder().encode(collector.snapshot()), as: UTF8.self)
        #expect(!serialized.contains("private") && !serialized.contains("127.0.0.1"))
        #expect(fake.recordedRequests().count == 2)
    }

    @Test func unterminatedFinalPhysicalLineIsMeasuredOnlyAfterItsCompleteBatch() async throws {
        for limit in [1, 2] {
            let collector = ProviderAttemptMeasurements()
            let fake = ScriptedSSEHTTPTransport(steps: [.text("data: trailing-value")])
            let stream: AsyncThrowingStream<RichGenerationEvent, Error> = ProviderAttemptMeasurements.$current.withValue(collector) {
                GeneratorSupport.runStream(providerName: "fixture", buildRequest: { HTTPRequest(url: Self.endpoint) },
                    transport: fake, initialModel: "fixture", limits: .init(outputEvents: limit),
                    processEvent: { event, state in .init(events: [.textDelta(event.data), .finished(state.makeUsage())], isDone: true) },
                    finalize: { _ in [] })
            }
            var count = 0, cut = false
            do { for try await _ in stream { count += 1 } }
            catch let failure as GenerationCutOff { cut = failure.cause == .responseCapacityExceeded }
            let row = try #require(collector.snapshot().attempts.first)
            #expect(row.firstHTTPBodyAbsent && (row.firstEnqueuedTextUS != nil) == (limit == 2))
            #expect(count == (limit == 1 ? 0 : 2) && cut == (limit == 1))
            #expect(row.outcome == (limit == 1 ? .cut : .finished))
        }
    }

    @Test func disabledScopeAndPreparationFailureDoNotStartExtraRequests() async throws {
        #expect(ProviderAttemptMeasurements.current == nil)
        let collector = ProviderAttemptMeasurements()
        let fake = ScriptedSSEHTTPTransport(steps: [.text("data: ok\n\ndata: [DONE]\n\n")])
        #expect(try await Self.consume(Self.run(fake)) == ["ok"])
        let broken: AsyncThrowingStream<GenerationEvent, Error> = ProviderAttemptMeasurements.$current.withValue(collector) {
            GeneratorSupport.runStream(providerName: "fixture", buildRequest: { throw LumiereError.invalidInput("private-value") },
                transport: fake, initialModel: "fixture", processEvent: { _, _ in .init() }, finalize: { _ in [] })
        }
        await #expect(throws: (any Error).self) { try await Self.consume(broken) }
        let samples = collector.snapshot().attempts
        try #require(samples.count == 1)
        #expect(samples[0].outcome == .failed && samples[0].terminalUS != nil)
        #expect(samples[0].preparedUS == nil && samples[0].firstHTTPBodyAbsent && samples[0].firstEnqueuedTextUS == nil)
        #expect(fake.recordedRequests().count == 1)
    }

    @Test func emptyOnlyAndExcessBudgetDoNotBecomeFirstTextOrCompletion() async throws {
        let collector = ProviderAttemptMeasurements(), fake = ScriptedSSEHTTPTransport(
            steps: [.text("data: empty\n\ndata: [DONE]\n\n")])
        let first = ProviderAttemptMeasurements.$current.withValue(collector) { Self.run(fake) }
        #expect(try await Self.consume(first) == [""])
        fake.setSteps([.text("data: unexpected\n\ndata: [DONE]\n\n")])
        let second = ProviderAttemptMeasurements.$current.withValue(collector) {
            Self.run(fake, limits: .init(wireBytes: 1))
        }
        await #expect(throws: GenerationCutOff(cause: .responseCapacityExceeded)) { try await Self.consume(second) }
        let rows = collector.snapshot().attempts
        #expect(rows.map(\.outcome) == [.finished, .cut])
        #expect(rows.allSatisfy { $0.firstEnqueuedTextUS == nil && $0.firstHTTPBodyAbsent })
        #expect(fake.recordedRequests().count == 2)
    }

    @Test func existingEffortRetryOwnsItsOwnSlotAndNeverReplaysPartialText() async throws {
        for afterOutput in [false, true] {
            let collector = ProviderAttemptMeasurements()
            let denied = LumiereError.http(status: 400, bodyPreview: "fixture")
            let first = ScriptedSSEHTTPTransport(steps: afterOutput ? [.text("data: written\n\n"), .fail(denied)] : [.fail(denied)])
            let second = ScriptedSSEHTTPTransport(steps: [.text("data: second\n\ndata: [DONE]\n\n")])
            let stream = ProviderAttemptMeasurements.$current.withValue(collector) {
                GeneratorSupport.withEffortFallback(ladder: ["first", nil], model: "fixture", memory: .init()) { value in
                    Self.run(value == nil ? second : first)
                }
            }
            if afterOutput {
                await #expect(throws: (any Error).self) { try await Self.consume(stream) }
            } else {
                #expect(try await Self.consume(stream) == ["second"])
            }
            let rows = collector.snapshot().attempts
            try #require(rows.map(\.outcome) == (afterOutput ? [.failed] : [.failed, .finished]))
            #expect(first.recordedRequests().count == 1 && second.recordedRequests().count == (afterOutput ? 0 : 1))
            #expect((rows[0].firstEnqueuedTextUS != nil) == afterOutput)
            if !afterOutput { #expect(rows[1].firstEnqueuedTextUS != nil) }
        }
    }

    @Test func preCancelledScopeHasNoRequestAndNoFalseStages() async throws {
        let collector = ProviderAttemptMeasurements(), fake = ScriptedSSEHTTPTransport(steps: [.waitUntilCancelled])
        let first = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return ProviderAttemptMeasurements.$current.withValue(collector) { Self.run(fake) }
        }.value
        await #expect(throws: LumiereError.cancelled) { try await Self.consume(first) }
        let sample = try #require(collector.snapshot().attempts.first)
        #expect(sample.outcome == .cancelled && sample.preparedUS == nil && sample.firstHTTPBodyAbsent && sample.firstEnqueuedTextUS == nil)
        #expect(fake.recordedRequests().isEmpty)
    }

    @Test func stopAfterFirstTextKeepsThatAttemptCancelledWithoutReplay() async throws {
        let collector = ProviderAttemptMeasurements()
        let fake = ScriptedSSEHTTPTransport(steps: [.text("data: private-text\n\ndata: barrier\n\n"), .waitUntilCancelled])
        let (seen, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let first: AsyncThrowingStream<GenerationEvent, Error> = ProviderAttemptMeasurements.$current.withValue(collector) {
            GeneratorSupport.runStream(providerName: "fixture", buildRequest: { HTTPRequest(url: Self.endpoint) },
                transport: fake, initialModel: "fixture", processEvent: { event, _ in
                    // Producer-side barrier AFTER the preceding event was enqueued, without sleeping or reading a clock.
                    if event.data == "barrier" { signal.yield(()); signal.finish(); return .init() }
                    return .init(events: [.textDelta(event.data)])
                }, finalize: { _ in [] })
        }
        let consumer = Task {
            defer { signal.finish() }
            do { for try await _ in first {} } catch {}
        }
        var observed = false
        for await _ in seen { observed = true; break }
        consumer.cancel()
        await consumer.value
        try #require(observed)
        let rows = collector.snapshot().attempts
        try #require(rows.count == 1)
        #expect(rows[0].outcome == .cancelled && rows[0].firstEnqueuedTextUS != nil && rows[0].firstHTTPBodyAbsent)
        #expect(fake.recordedRequests().count == 1)
    }

    @Test func syntheticLoopbackWarmAndFreshReportOnlyAdmitted2xxBodies() async throws {
        let server = try LocalHTTPServer()
        defer { server.stop() }
        server.setResponse(.init(status: 200, contentType: "text/event-stream", body: ": beat\n\ndata: value\n\ndata: [DONE]\n\n"), for: "/phase")
        server.setResponse(.init(status: 403, contentType: "text/event-stream", body: "data: refused\n\n"), for: "/no")
        let transport = URLSessionTransport(configuration: .ephemeral, keepAlive: nil), collector = ProviderAttemptMeasurements()
        for fresh in [false, true] {
            let stream = ProviderAttemptMeasurements.$current.withValue(collector) {
                HTTPConnectionScope.$requiresFreshConnection.withValue(fresh) { Self.run(transport, url: server.url("/phase")) }
            }
            #expect(try await Self.consume(stream) == ["value"])
        }
        let forbidden = ProviderAttemptMeasurements.$current.withValue(collector) { Self.run(transport, url: server.url("/no")) }
        await #expect(throws: (any Error).self) { try await Self.consume(forbidden) }
        let samples = collector.snapshot().attempts
        try #require(samples.map(\.outcome) == [.finished, .finished, .failed])
        for row in samples.prefix(2) {
            let stages = [row.preparedUS, row.resumeRequestedUS, row.firstAcceptedHTTPBodyUS, row.firstEnqueuedTextUS, row.terminalUS].compactMap { $0 }
            #expect(stages.count == 5 && stages == stages.sorted())
        }
        #expect(samples[2].resumeRequestedUS != nil && samples[2].firstAcceptedHTTPBodyUS == nil && samples[2].firstEnqueuedTextUS == nil)
        #expect(server.recordedRequests.map(\.path) == ["/phase", "/phase", "/no"])
        #expect(transport.freshSessionsOpened == 1)
        // A separate QA harness opts into these synthetic numeric samples. No production logger,
        // file access, server input, text, URL, host, model or request identifier is exported.
        if ProcessInfo.processInfo.environment["LUMIERE_QA_PROVIDER_ATTEMPT_TRACE"] == "1" {
            print("R12-PROVIDER-ATTEMPTS " + String(decoding: try JSONEncoder().encode(collector.snapshot()), as: UTF8.self))
        }
    }
}

private extension ProviderAttemptMeasurements.Sample {
    var firstHTTPBodyAbsent: Bool { firstAcceptedHTTPBodyUS == nil && resumeRequestedUS == nil }
}
