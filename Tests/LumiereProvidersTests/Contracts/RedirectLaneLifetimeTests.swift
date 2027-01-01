import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import LumiereCore
@testable import LumiereProviders

@Suite("Redirect refusal belongs to a live HTTP delegate lane")
struct RedirectLaneLifetimeTests {
    private static let from = URL(string: "http://127.0.0.1:53120/start")!
    private static let to = URL(string: "http://127.0.0.1:53120/next")!

    // Suspended URLSession tasks + directly delivered delegate callbacks only.
    // No calls to resume, sockets, accounts, credentials or other domains.
    private static func redirect(_ d: HTTPStreamDelegate, session: URLSession, task: URLSessionTask,
                                 expectedAllowed: Bool) throws {
        let response = try #require(HTTPURLResponse(url: from, statusCode: 302, httpVersion: nil,
                                                    headerFields: ["Location": "/next"]))
        d.urlSession(session, task: task, willPerformHTTPRedirection: response,
                     newRequest: URLRequest(url: to)) { result in
            #expect((result?.url == to) == expectedAllowed)
        }
    }

    private static func read(_ s: AsyncThrowingStream<Data, Error>) async throws -> Data {
        var b = Data()
        for try await data in s { b.append(data) }
        return b
    }

    @Test func untrackedAndLateRefusalsCannotBecomeStateInTheNextRegistration() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let d = HTTPStreamDelegate(refuseAllRedirects: true)
        for cancellationFirst in [false, true] {
            let task = session.dataTask(with: Self.from)
            if cancellationFirst {
                let (_, oldSink) = AsyncThrowingStream<Data, Error>.makeStream()
                d.register(oldSink, for: task.taskIdentifier, countingSSE: true)
                d.unregister(task.taskIdentifier); oldSink.finish()
            }
            // The late or untracked redirect must still be refused immediately.
            try Self.redirect(d, session: session, task: task, expectedAllowed: false)
            d.urlSession(session, task: task, didCompleteWithError: nil)
            // A sentinel registration deliberately reuses this test token (not a
            // claim that URLSession normally recycles IDs) to expose orphan state.
            let (s, sink) = AsyncThrowingStream<Data, Error>.makeStream()
            d.register(sink, for: task.taskIdentifier, countingSSE: true)
            d.urlSession(session, dataTask: task, didReceive: Data([65]))
            d.urlSession(session, task: task, didCompleteWithError: nil)
            #expect(try await Self.read(s) == Data([65]))
        }
    }

    @Test func activeStreamingRefusalWinsAndAnUnrelatedLaneStillFinishes() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let d = HTTPStreamDelegate(refuseAllRedirects: true)
        let denied = session.dataTask(with: Self.from), other = session.dataTask(with: Self.from)
        let (a, ac) = AsyncThrowingStream<Data, Error>.makeStream()
        let (b, bc) = AsyncThrowingStream<Data, Error>.makeStream()
        d.register(ac, for: denied.taskIdentifier, countingSSE: true); d.register(bc, for: other.taskIdentifier, countingSSE: true)
        try Self.redirect(d, session: session, task: denied, expectedAllowed: false)
        d.urlSession(session, dataTask: other, didReceive: Data([12]))
        d.urlSession(session, task: denied, didCompleteWithError: CancellationError())
        d.urlSession(session, task: other, didCompleteWithError: nil)
        let expected = try #require(HTTPRedirectPolicy.refusalReason(from: Self.from, to: Self.to, refuseAll: true))
        await #expect(throws: LumiereError.network(expected)) { try await Self.read(a) }
        #expect(try await Self.read(b) == Data([12]))
    }

    @Test func activeBoundedRefusalWinsAtBodyOrAtCompletion() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let d = HTTPStreamDelegate(refuseAllRedirects: true)
        for bodyArrives in [false, true] {
            let task = session.dataTask(with: Self.from)
            let (s,c) = AsyncThrowingStream<HTTPResponse, Error>.makeStream()
            d.registerBounded(c, for: task.taskIdentifier, maximumBytes: 16)
            try Self.redirect(d, session: session, task: task, expectedAllowed: false)
            if bodyArrives { d.urlSession(session, dataTask: task, didReceive: Data([12])) }
            d.urlSession(session, task: task, didCompleteWithError: nil)
            let expected = try #require(HTTPRedirectPolicy.refusalReason(from: Self.from, to: Self.to, refuseAll: true))
            await #expect(throws: LumiereError.network(expected)) { for try await _ in s {} }
        }
    }

    @Test func allowedSameOriginDoesNotAttachARefusalToTrackedStream() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let d = HTTPStreamDelegate(refuseAllRedirects: false), task = session.dataTask(with: Self.from)
        let (s,c) = AsyncThrowingStream<Data, Error>.makeStream()
        d.register(c, for: task.taskIdentifier, countingSSE: true)
        try Self.redirect(d, session: session, task: task, expectedAllowed: true)
        d.urlSession(session, dataTask: task, didReceive: Data([12])); d.urlSession(session, task: task, didCompleteWithError: nil)
        #expect(try await Self.read(s) == Data([12]))
    }
}
