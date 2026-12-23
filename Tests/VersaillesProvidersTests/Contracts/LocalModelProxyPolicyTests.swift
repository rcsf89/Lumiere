import Foundation
import Testing
@testable import VersaillesProviders
import VersaillesCore

@Suite("Local model transport and process proxy settings")
struct LocalModelProxyPolicyTests {
    @Test func treatsEveryNonemptyProxyAsBlockingRegardlessOfBypassOrCapitalisation() {
        for name in ["http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY", "All_Proxy"] {
            #expect(LocalModelProxyPolicy.blocksRequest(in: [name: "configured"]))
            #expect(LocalModelProxyPolicy.blocksRequest(in: [name: " ", "no_proxy": "*"]))
            #expect(!LocalModelProxyPolicy.blocksRequest(in: [name: ""]))
        }
        #expect(!LocalModelProxyPolicy.blocksRequest(in: ["no_proxy": "*", "proxy_label": "unused"]))
    }

    @Test func bufferedAndStreamingRequestsReturnFixedErrorWithoutTouchingNetwork() async throws {
        let proxyMarker = "never-include-this-value"
        let transport = URLSessionTransport.forLoopbackModels(proxyEnvironment: { ["https_proxy": proxyMarker] })
        // A non-network URL prevents accidental outbound I/O even if the guard regresses.
        let request = HTTPRequest(url: try #require(URL(string: "about:blank")))
        do {
            _ = try await transport.send(request)
            Issue.record("Buffered request did not stop")
        } catch { #expect((error as? VersaillesError) == LocalModelProxyPolicy.blocked) }
        for fresh in [false, true] {
            await HTTPConnectionScope.$requiresFreshConnection.withValue(fresh) {
                do {
                    for try await _ in transport.stream(request) {}
                    Issue.record("Stream did not stop")
                } catch { #expect((error as? VersaillesError) == LocalModelProxyPolicy.blocked) }
            }
        }
        #expect(transport.freshSessionsOpened == 0)
        #expect(!String(describing: LocalModelProxyPolicy.blocked).contains(proxyMarker))
    }

    @Test func rechecksInheritedProxyBeforeCreatingFreshSession() async throws {
        let counter = LockedProxyEnvironment()
        let transport = URLSessionTransport.forLoopbackModels(proxyEnvironment: { counter.read() })
        let request = HTTPRequest(url: try #require(URL(string: "about:blank")))
        await HTTPConnectionScope.$requiresFreshConnection.withValue(true) {
            do {
                for try await _ in transport.stream(request) {}
                Issue.record("Fresh stream ignored proxy change")
            } catch { #expect((error as? VersaillesError) == LocalModelProxyPolicy.blocked) }
        }
        #expect(transport.freshSessionsOpened == 0)
        #expect(counter.numberOfReads == 2)
    }
}

private final class LockedProxyEnvironment: @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0
    var numberOfReads: Int { lock.withLock { reads } }
    func read() -> [String: String] {
        lock.withLock {
            reads += 1
            return reads == 1 ? [:] : ["ALL_PROXY": "configured"]
        }
    }
}
