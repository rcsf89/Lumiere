import Foundation
import Testing
import LumiereCore
import LumiereProviders
@testable import LumiereWindows

/// The base transport never opens a URLSession. All bytes, requests and
/// cancellation observations belong to this isolated fixture.
@Suite("Windows session stream admission", .timeLimit(.minutes(1)))
struct WindowsSessionStreamAdmissionTests {
    private static let body = Data([1, 2, 3])

    private final class Probe: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        private let held: Bool
        private let started = AsyncStream<Void>.makeStream()
        private let payload = AsyncThrowingStream<Data, Error>.makeStream()
        var streamCount: Int { lock.withLock { calls } }

        init(held: Bool = false) { self.held = held }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            throw LumiereError.invalidInput("Fixture does not send buffered HTTP requests")
        }

        func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
            lock.withLock { calls += 1 }
            started.continuation.yield(())
            started.continuation.finish()
            if !held {
                payload.continuation.yield(WindowsSessionStreamAdmissionTests.body)
                payload.continuation.finish()
            }
            return payload.stream
        }

        func waitForStart() async -> Bool {
            for await _ in started.stream { return true }
            return false
        }

        func finishWithLateChunk() {
            payload.continuation.yield(WindowsSessionStreamAdmissionTests.body)
            payload.continuation.finish()
        }
    }

    private static func request() throws -> HTTPRequest {
        let url = try #require(URL(string: "http://127.0.0.1:1234/v1/chat/completions"))
        return HTTPRequest(url: url, method: "POST", headers: ["Accept": "text/event-stream"])
    }

    private static func collect(_ stream: AsyncThrowingStream<Data, Error>) async
        -> (chunks: [Data], error: (any Error)?) {
        var chunks: [Data] = []
        do {
            for try await data in stream { chunks.append(data) }
            return (chunks, nil)
        } catch { return (chunks, error) }
    }

    @Test func alreadyCancelledCallerCannotCreateABaseStream() async throws {
        let base = Probe()
        let boundary = WindowsSessionBoundary(generation: 1)
        try #require(boundary.activate(vision: false))
        defer { boundary.revoke() }
        let transport = WindowsSessionTransport(boundary: boundary, base: base)
        let request = try Self.request()
        // Invoke stream() while its caller is already cancelled. Return the
        // result to an uncancelled observer, so this does not race a later
        // consumer cancellation against an accidentally started pump.
        let stream = await Task { () -> AsyncThrowingStream<Data, Error> in
            withUnsafeCurrentTask { $0?.cancel() }
            return transport.stream(request)
        }.value
        let result = await Self.collect(stream)
        #expect(result.error is CancellationError)
        #expect(result.chunks.isEmpty)
        #expect(base.streamCount == 0)
    }

    @Test func activeInvocationDeliversExactlyOneBaseStream() async throws {
        let base = Probe()
        let boundary = WindowsSessionBoundary(generation: 2)
        try #require(boundary.activate(vision: false))
        defer { boundary.revoke() }
        let transport = WindowsSessionTransport(boundary: boundary, base: base)
        let request = try Self.request()
        let result = await Self.collect(transport.stream(request))
        #expect(result.error == nil)
        #expect(result.chunks == [Self.body])
        #expect(base.streamCount == 1)
    }

    @Test func revokedInvocationCannotUseANewCoordinatorAuthority() async throws {
        let base = Probe()
        let old = WindowsSessionBoundary(generation: 3)
        try #require(old.activate(vision: false))
        old.revoke()
        let replacement = WindowsSessionBoundary(generation: 4)
        try #require(replacement.activate(vision: false))
        defer { replacement.revoke() }
        let request = try Self.request()
        let result = await Self.collect(WindowsSessionTransport(boundary: old, base: base).stream(request))
        #expect(result.error is CancellationError)
        #expect(result.chunks.isEmpty)
        #expect(base.streamCount == 0)
    }

    @Test func revokedInFlightStreamRejectsLateChunk() async throws {
        let base = Probe(held: true)
        let boundary = WindowsSessionBoundary(generation: 5)
        try #require(boundary.activate(vision: false))
        let request = try Self.request()
        let stream = WindowsSessionTransport(boundary: boundary, base: base).stream(request)
        let consumer = Task { await Self.collect(stream) }
        defer { consumer.cancel(); boundary.revoke(); base.finishWithLateChunk() }
        try #require(await base.waitForStart())
        #expect(base.streamCount == 1)
        boundary.revoke()
        // A request already handed to a transport cannot be recalled here;
        // this fence guarantees its late response is never forwarded.
        base.finishWithLateChunk()
        let result = await consumer.value
        #expect(result.error is CancellationError)
        #expect(result.chunks.isEmpty)
        #expect(base.streamCount == 1)
    }
}
