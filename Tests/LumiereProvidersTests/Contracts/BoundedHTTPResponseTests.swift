import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import LumiereProviders

@Suite("Explicit buffered HTTP response limit", .timeLimit(.minutes(1)))
struct BoundedHTTPResponseTests {
    @Test func fragmentedBodyFitsExactlyAndOverflowNeverAppends() throws {
        var body = BoundedHTTPBody(maximumBytes: 5)
        try body.append(Data([1, 2]))
        try body.append(Data())
        try body.append(Data([3, 4, 5]))
        #expect(body.data == Data([1, 2, 3, 4, 5]))
        #expect(throws: HTTPResponseTooLarge.self) { try body.append(Data([6])) }
        #expect(body.data == Data([1, 2, 3, 4, 5]))
        var empty = BoundedHTTPBody(maximumBytes: 2)
        #expect(throws: HTTPResponseTooLarge.self) { try empty.append(Data([1, 2, 3])) }
        #expect(empty.data.isEmpty)
    }

    @Test func cappedRequestRoundTripsWithNoWireHeaderAndLegacyRequestsStayCompatible() throws {
        let request = HTTPRequest(url: try #require(URL(string: "http://127.0.0.1:1234/v1/models")), maximumResponseBytes: 1024)
        let decoded = try JSONDecoder().decode(HTTPRequest.self, from: JSONEncoder().encode(request))
        #expect(decoded == request)
        #expect(decoded.headers.isEmpty)
        let old = try JSONDecoder().decode(HTTPRequest.self, from: Data(#"{"url":"http://127.0.0.1:1234","method":"GET","headers":{}}"#.utf8))
        #expect(old.maximumResponseBytes == nil)
    }

    @Test func boundedLaneRejectsBeforeCompletionEvenWithNoConsumerAndCannotRecoverFromOverflow() async throws {
        // Suspended URLSession task, never resumed; invoke the delegate's exact
        // accumulation boundary without a socket or a real HTTP response.
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: try #require(URL(string: "http://127.0.0.1:1234/fixture")))
        let delegate = HTTPStreamDelegate()
        let (stream, continuation) = AsyncThrowingStream<HTTPResponse, Error>.makeStream()
        delegate.registerBounded(continuation, for: task.taskIdentifier, maximumBytes: 3)
        delegate.urlSession(session, dataTask: task, didReceive: Data([1]))
        delegate.urlSession(session, dataTask: task, didReceive: Data([2, 3]))
        delegate.urlSession(session, dataTask: task, didReceive: Data([4]))
        delegate.urlSession(session, dataTask: task, didReceive: Data([5]))
        delegate.urlSession(session, task: task, didCompleteWithError: nil)
        var results = 0
        do {
            for try await _ in stream { results += 1 }
            Issue.record("Oversized response became successful")
        } catch { #expect(error is HTTPResponseTooLarge) }
        #expect(results == 0)
    }

    @Test func boundedRealTransportPreservesStatusAndExactBodyAndRefusesOversize() async throws {
        // Only the unchanged synthetic loopback fixture; no real providers.
        let server = try LocalHTTPServer()
        defer { server.stop() }
        let transport = URLSessionTransport.forLoopbackModels(proxyEnvironment: { [:] })
        server.setResponse(.init(status: 200, contentType: "application/json", body: "{\"ok\":1}"), for: "/small")
        server.setResponse(.init(status: 403, contentType: "application/json", body: "denied"), for: "/denied")
        let body = Data("{\"ok\":1}".utf8)
        let result = try await transport.send(HTTPRequest(url: server.url("/small"), maximumResponseBytes: body.count))
        #expect(result.statusCode == 200)
        #expect(result.body == body)
        let denied = try await transport.send(HTTPRequest(url: server.url("/denied"), maximumResponseBytes: 16))
        #expect(denied.statusCode == 403)
        #expect(denied.body == Data("denied".utf8))
        await #expect(throws: HTTPResponseTooLarge.self) {
            _ = try await transport.send(HTTPRequest(url: server.url("/small"), maximumResponseBytes: body.count - 1))
        }
        #expect(server.recordedRequests.map(\.path) == ["/small", "/denied", "/small"])
        #expect(server.recordedRequests.allSatisfy { $0.headers["authorization"] == nil && $0.headers["cookie"] == nil })
    }

    @Test func cappedLoopbackStillRefusesEveryRedirectAndNeverContactsOtherOrigin() async throws {
        let server = try LocalHTTPServer()
        defer { server.stop() }
        let other = try LocalHTTPServer()
        defer { other.stop() }
        server.redirectLocation = other.url("/ok").absoluteString
        let transport = URLSessionTransport.forLoopbackModels(proxyEnvironment: { [:] })
        do {
            _ = try await transport.send(HTTPRequest(url: server.url("/redirect-elsewhere"), maximumResponseBytes: 1024))
            Issue.record("Capped local request followed a redirect")
        } catch { }
        #expect(server.recordedRequests.map(\.path) == ["/redirect-elsewhere"])
        #expect(other.recordedRequests.isEmpty)
    }

    @Test func preCancelledCappedRequestIsNeverSent() async throws {
        let server = try LocalHTTPServer()
        defer { server.stop() }
        let transport = URLSessionTransport.forLoopbackModels(proxyEnvironment: { [:] })
        let request = HTTPRequest(url: server.url("/ok"), maximumResponseBytes: 16)
        let failed = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await transport.send(request); return false } catch { return true }
        }.value
        #expect(failed)
        #expect(server.recordedRequests.isEmpty)
    }
}
