import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import LumiereProviders
import LumiereCore
import LumiereTestSupport

@Suite("Bounded SSE response budgets", .timeLimit(.minutes(1)))
struct ResponseStreamingBudgetTests {
    private static let cut = GenerationCutOff(cause: .responseCapacityExceeded)
    private static let delta = ToolCallDelta(index: 0, id: "call", name: "synthetic", argumentsDelta: "{}")
    private static let completed = ToolCall(id: "call", name: "synthetic", argumentsJSON: "{}")

    /// The shared SSE pipeline accepts a synthetic rich-control batch on its terminal frame.
    /// Nothing here resolves a provider, invokes a tool, opens a socket or uses a secret.
    private static func run(_ transport: any HTTPTransport, limits: ResponseStreamingLimits)
        -> AsyncThrowingStream<RichGenerationEvent, Error> {
        GeneratorSupport.runStream(providerName: "fixture", requiredTerminator: "[DONE]",
            buildRequest: { HTTPRequest(url: URL(string: "http://127.0.0.1:1234/v1/chat/completions")!) },
            transport: transport, initialModel: "fixture", limits: limits,
            httpErrorMapper: { _ in Issue.record("Capacity error reached HTTP mapper"); return nil },
            processEvent: { event, state in
                switch event.data {
                case "tool": return .init(events: [.toolCallDelta(delta)])
                case "[DONE]": return .init(events: [.toolCallCompleted(completed), .finished(state.makeUsage())], isDone: true)
                default: return .init(events: [.textDelta(event.data)])
                }
            }, finalize: { state in [.finished(state.makeUsage())] })
    }

    private static func collect(_ stream: AsyncThrowingStream<RichGenerationEvent, Error>) async
        -> (events: [RichGenerationEvent], error: (any Error)?) {
        var events: [RichGenerationEvent] = []
        do {
            for try await event in stream { events.append(event) }
            return (events, nil)
        } catch { return (events, error) }
    }

    @Test func invalidInjectedLimitsCloseTheBudgetWithoutTrapping() throws {
        for limits: ResponseStreamingLimits in [.init(wireBytes: 0), .init(chunks: -1),
                .init(frames: 0), .init(framesPerFeed: Int.min), .init(outputEvents: 0)] {
            var budget = ResponseStreamingBudget(limits)
            #expect(budget.nextFeedMaximum == 0)
            #expect(throws: Self.cut) { try budget.consumeChunk(bytes: 0) }
            #expect(throws: Self.cut) { try budget.consumeFrames(1) }
            #expect(throws: Self.cut) { try budget.consumeOutputEvents(1) }
        }
    }

    @Test func exactBudgetPreservesTextFragmentsControlCompletionAndFinalOrder() async throws {
        let a = "data: olá\n\n", b = "data: tool\n\n", end = "data: [DONE]\n\n"
        let transport = ScriptedSSEHTTPTransport(steps: [.text(a), .text(b), .text(end)])
        let result = await Self.collect(Self.run(transport, limits: .init(
            wireBytes: (a + b + end).utf8.count, chunks: 3, frames: 3, framesPerFeed: 3, outputEvents: 4)))
        #expect(result.error == nil)
        #expect(result.events.count == 4)
        #expect(Array(result.events.prefix(3)) == [.textDelta("olá"), .toolCallDelta(Self.delta), .toolCallCompleted(Self.completed)])
        guard case .finished? = result.events.last else { Issue.record("Missing terminal event"); return }
        #expect(transport.recordedRequests().count == 1)
    }

    @Test func overflowingTerminalBundleEmitsNeitherCompletionNorFinishedAndCancelsSource() async {
        // A previous fragment fits; the two-event terminal batch does not. No
        // completed call can escape merely because the final event did not fit.
        let transport = ScriptedSSEHTTPTransport(steps: [.text("data: tool\n\n"), .text("data: [DONE]\n\n"), .waitUntilCancelled])
        let result = await Self.collect(Self.run(transport, limits: .init(outputEvents: 2)))
        #expect(result.events == [.toolCallDelta(Self.delta)])
        #expect((result.error as? GenerationCutOff) == Self.cut)
        await transport.waitForCancellation()
        #expect(transport.cancelledStreamCount() == 1)
        #expect(transport.recordedRequests().count == 1)
    }

    @Test func overBudgetCoalescedFeedEmitsNothingEvenWhenDoneAppearsEarlierInCallback() async {
        let transport = ScriptedSSEHTTPTransport(steps: [.text("data: tool\n\ndata: [DONE]\n\ndata: extra\n\n")])
        for limits: ResponseStreamingLimits in [.init(frames: 2), .init(framesPerFeed: 2)] {
            let result = await Self.collect(Self.run(transport, limits: limits))
            #expect(result.events.isEmpty)
            #expect((result.error as? GenerationCutOff) == Self.cut)
        }
        #expect(transport.recordedRequests().count == 2)
    }

    @Test func cumulativeWireAndCallbackBudgetsDoNotDependOnConsumerPace() async {
        let a = "data: A\n\n", b = "data: B\n\n"
        for limits: ResponseStreamingLimits in [.init(wireBytes: a.utf8.count + b.utf8.count - 1), .init(chunks: 1), .init(frames: 1)] {
            let transport = ScriptedSSEHTTPTransport(steps: [.text(a), .text(b), .text("data: [DONE]\n\n")])
            let result = await Self.collect(Self.run(transport, limits: limits))
            #expect(result.events == [.textDelta("A")])
            #expect((result.error as? GenerationCutOff) == Self.cut)
            #expect(transport.recordedRequests().count == 1)
        }
    }

    @Test func malformedTailWithinBudgetRemainsDecodingErrorNotSuccessfulTermination() async {
        var bytes = Data("data: tool\n\ndata: [DONE]\n\ndata: ".utf8)
        bytes.append(contentsOf: [0xff, 0x0a])
        let transport = ScriptedSSEHTTPTransport(steps: [.chunk(bytes)])
        // Here the raw failure is decoding, not capacity. Use a mapper that does
        // not assert about other error types (the normalizer still preserves it).
        let stream: AsyncThrowingStream<RichGenerationEvent, Error> = GeneratorSupport.runStream(
            providerName: "fixture", requiredTerminator: "[DONE]",
            buildRequest: { HTTPRequest(url: URL(string: "http://127.0.0.1:1234")!) }, transport: transport,
            initialModel: "fixture", processEvent: { event, _ in .init(events: [.textDelta(event.data)]) }, finalize: { _ in [] })
        let result = await Self.collect(stream)
        #expect(result.events.isEmpty)
        guard case .decoding? = result.error as? LumiereError else { Issue.record("Expected decoding error"); return }
        #expect(transport.recordedRequests().count == 1)
    }

    @Test func overflowBeforeAnyOutputCannotTriggerAnotherEffortAttempt() async {
        let transport = ScriptedSSEHTTPTransport(steps: [.text("data: tool\n\n")])
        let stream = GeneratorSupport.withEffortFallback(ladder: ["minimal", "low", nil], model: "fixture",
            memory: .init(), isRefusal: { _ in true }) { _ in
                Self.run(transport, limits: .init(wireBytes: 1))
            }
        let result = await Self.collect(stream)
        #expect(result.events.isEmpty)
        #expect((result.error as? GenerationCutOff) == Self.cut)
        #expect(transport.recordedRequests().count == 1)
        #expect((GeneratorSupport.normalizeError(Self.cut, cancelled: false) as? GenerationCutOff) == Self.cut)
    }

    @Test func preCancelledCapacityStreamDoesNotOpenAnyRequest() async {
        let transport = ScriptedSSEHTTPTransport(steps: [.text("data: tool\n\n")])
        let stream = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return Self.run(transport, limits: .init(wireBytes: 1))
        }.value
        let result = await Self.collect(stream)
        #expect(result.events.isEmpty)
        #expect((result.error as? LumiereError) == .cancelled)
        #expect(transport.recordedRequests().isEmpty)
    }

    @Test func rawTransportBoundsIdleConsumerWithoutDroppingAcceptedBytesOrAffectingOtherLanes() async throws {
        // These data tasks are created suspended and never resumed. Directly
        // exercise delegate admission/termination; there is no real socket.
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: "http://127.0.0.1:1234/fixture"))
        let task = session.dataTask(with: url), other = session.dataTask(with: url)
        let delegate = HTTPStreamDelegate(streamingLimits: .init(wireBytes: 3, chunks: 2))
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let (otherStream, otherContinuation) = AsyncThrowingStream<Data, Error>.makeStream()
        delegate.register(continuation, for: task.taskIdentifier, countingSSE: true)
        delegate.register(otherContinuation, for: other.taskIdentifier, countingSSE: true)
        delegate.urlSession(session, dataTask: task, didReceive: Data("a".utf8))
        delegate.urlSession(session, dataTask: task, didReceive: Data("bc".utf8))
        delegate.urlSession(session, dataTask: task, didReceive: Data("d".utf8))
        delegate.urlSession(session, dataTask: task, didReceive: Data("x".utf8))
        delegate.urlSession(session, task: task, didCompleteWithError: nil)
        delegate.urlSession(session, dataTask: other, didReceive: Data("ok".utf8))
        delegate.urlSession(session, task: other, didCompleteWithError: nil)
        var received: [Data] = []
        do {
            for try await chunk in stream { received.append(chunk) }
            Issue.record("Overflow was silently treated as a successful response")
        } catch { #expect((error as? GenerationCutOff) == Self.cut) }
        #expect(received == [Data("a".utf8), Data("bc".utf8)])
        var otherReceived: [Data] = []
        for try await chunk in otherStream { otherReceived.append(chunk) }
        #expect(otherReceived == [Data("ok".utf8)])
    }

    @Test func evenEmptySSECallbacksExhaustCountButNonSSEAudioLaneIsUnchanged() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: "http://127.0.0.1:1234/fixture"))
        let sse = session.dataTask(with: url), audio = session.dataTask(with: url)
        let delegate = HTTPStreamDelegate(streamingLimits: .init(wireBytes: 1, chunks: 1))
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let (audioStream, audioContinuation) = AsyncThrowingStream<Data, Error>.makeStream()
        delegate.register(continuation, for: sse.taskIdentifier, countingSSE: true)
        delegate.register(audioContinuation, for: audio.taskIdentifier)
        delegate.urlSession(session, dataTask: sse, didReceive: Data())
        delegate.urlSession(session, dataTask: sse, didReceive: Data())
        delegate.urlSession(session, task: sse, didCompleteWithError: nil)
        let audioData = Data([1, 2, 3])
        delegate.urlSession(session, dataTask: audio, didReceive: audioData)
        delegate.urlSession(session, task: audio, didCompleteWithError: nil)
        var count = 0
        do {
            for try await _ in stream { count += 1 }
            Issue.record("Empty callback flood did not fail")
        } catch { #expect((error as? GenerationCutOff) == Self.cut) }
        #expect(count == 1)
        var audioReceived: [Data] = []
        for try await data in audioStream { audioReceived.append(data) }
        #expect(audioReceived == [audioData])
    }
}
