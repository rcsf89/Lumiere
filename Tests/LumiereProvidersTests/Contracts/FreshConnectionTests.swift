import Foundation
import Testing
import LumiereTestSupport
@testable import LumiereProviders

/// M1 (21/12/2026): the planner's one new try after a late first text goes out on a session of its
/// own, so it cannot wait on the warm connection the first call waited on.
@Suite("HTTPConnectionScope")
struct FreshConnectionTests {
    @Test("Inside the scope a stream uses a session of its own and reads the same bytes")
    func freshScopeUsesItsOwnSession() async throws {
        let server = try LocalHTTPServer()
        defer { server.stop() }
        let transport = URLSessionTransport(keepAlive: nil)

        // Preserve the actual error, but also distinguish a reset on a warm vs. fresh session
        // and whether the fixture accepted, read and wrote the request. Never dump headers.
        @Sendable func read(_ phase: String) async throws -> Data {
            var bytes = Data()
            do {
                for try await chunk in transport.stream(HTTPRequest(url: server.url("/stream"))) { bytes.append(chunk) }
            } catch {
                struct PhaseError: Error, CustomStringConvertible { let description: String }
                let native = error as NSError
                throw PhaseError(description: "\(phase): \(native.domain) \(native.code); \(server.diagnostics)")
            }
            return bytes
        }
        let warm = try await read("warm")
        #expect(transport.freshSessionsOpened == 0)

        let fresh = try await HTTPConnectionScope.$requiresFreshConnection.withValue(true) {
            // Started inside the scope, as a generator's request task is.
            try await Task {
                try await read("fresh")
            }.value
        }
        #expect(transport.freshSessionsOpened == 1)
        #expect(fresh == warm)
        #expect(String(data: fresh, encoding: .utf8) == "data: one\n\ndata: two\n\n")

        // Outside the scope again: back on the warm session.
        #expect(try await read("warm after fresh") == warm)
        #expect(transport.freshSessionsOpened == 1)
    }
}

@Suite("Loopback HTTP fixture wire")
struct LoopbackFixtureWireTests {
    @Test func splitPOSTCompletesOnlyAtLastDeclaredByte() {
        let header = "POST /synthetic HTTP/1.1\r\nHost: localhost\r\nContent-Length: 4"
        let envelope = Data((header + "\r\n\r\n").utf8) + Data([0, 0xFF, 0x3A, 0x0A])
        for offset in 0..<envelope.count {
            #expect(LoopbackFixtureWire.frame(Data(envelope.prefix(offset))) == .more)
        }
        #expect(LoopbackFixtureWire.frame(envelope) == .complete(header))
        #expect(LoopbackFixtureWire.frame(envelope + Data([1])) == .invalid)
    }

    @Test func refusesUnboundedAndAmbiguousBodiesWithoutDispatching() {
        for line in ["Content-Length: -1", "Content-Length: 999999999999999999999999",
                     "Content-Length: 2\r\nContent-Length: 2",
                     "Transfer-Encoding: chunked", "Content-Length: 65536"] {
            let frame = Data(("POST /test HTTP/1.1\r\n" + line + "\r\n\r\n").utf8)
            #expect(LoopbackFixtureWire.frame(frame) == .invalid)
        }
        let header = "GET /test HTTP/1.1\r\nHost: localhost"
        #expect(LoopbackFixtureWire.frame(Data((header + "\r\n\r\n").utf8)) == .complete(header))
        #expect(LoopbackFixtureWire.frame(Data(repeating: 65, count: LoopbackFixtureWire.limit)) == .invalid)
    }

    @Test func disconnectedPeerIsNotATerminalWinsockAcceptFailure() {
        for code: Int32 in [10004, 10035, 10053, 10054] { #expect(LoopbackFixtureWire.retryWindowsAccept(code)) }
        for code: Int32 in [10022, 10038, 10093] { #expect(!LoopbackFixtureWire.retryWindowsAccept(code)) }
    }
}
