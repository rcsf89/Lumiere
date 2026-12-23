import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesTestSupport
@testable import VersaillesWindows

/// Synthetic lifetime tests: no real screen, audio device, credential vault or network.
@Suite("Windows provider/session revocation")
struct WindowsSessionBoundaryTests {
    @Test func aTextOnlySessionNeverRequestsPixelsAndCannotBecomeVisualAfterRevoke() async {
        let boundary = WindowsSessionBoundary(generation: 1)
        let source = WindowsScreenSource(protectedFrameProvider: { _ in
            Issue.record("A text-only or revoked session requested a native capture")
            throw WindowsCaptureGate.unavailable
        }, protectedDispatchCheck: { _ in true }, protectedCaptureAllowed: { boundary.allowsCapture })
        #expect(!source.isCaptureAllowed)
        #expect(boundary.activate(vision: false))
        #expect(!source.isCaptureAllowed)
        #expect(throws: VersaillesError.self) { try boundary.captureGate.ticket() }
        do {
            _ = try await source.capture(ScreenObserverConfiguration().captureConfiguration)
            Issue.record("Text-only capture succeeded")
        } catch { }
        boundary.revoke()
        #expect(!boundary.activate(vision: true))
        #expect(!source.isCaptureAllowed)
    }

    @Test func onlyTheFreshCoordinatorCanOpenItsIndependentCaptureGate() throws {
        let old = WindowsSessionBoundary(generation: 7)
        #expect(old.activate(vision: true))
        #expect(try old.captureGate.ticket() == 7)
        old.revoke()
        let replacement = WindowsSessionBoundary(generation: 8)
        #expect(replacement.activate(vision: true))
        #expect(try replacement.captureGate.ticket() == 8)
        #expect(!old.activate(vision: true))
        #expect(throws: VersaillesError.self) { try old.captureGate.ticket() }
        #expect(!old.allowsCapture)
    }

    @Test func oldOrNotYetClaimedTransportsCannotDispatchRequests() async throws {
        let boundary = WindowsSessionBoundary(generation: 1)
        let base = MockHTTPTransport()
        let endpoint = try #require(URL(string: "https://fixture.invalid/v1"))
        base.addResponse(HTTPResponse(statusCode: 200), for: endpoint)
        let guardTransport = WindowsSessionTransport(boundary: boundary, base: base)
        let request = HTTPRequest(url: endpoint)
        do {
            _ = try await guardTransport.send(request)
            Issue.record("Unclaimed build sent a request")
        } catch { }
        #expect(base.recordedRequests().isEmpty)
        #expect(boundary.activate(vision: false))
        #expect(try await guardTransport.send(request).statusCode == 200)
        boundary.revoke()
        let replacement = WindowsSessionBoundary(generation: 2)
        #expect(replacement.activate(vision: true))
        do {
            _ = try await guardTransport.send(request)
            Issue.record("Revoked transport dispatched")
        } catch { }
        do {
            for try await _ in guardTransport.stream(request) {}
            Issue.record("Revoked stream started")
        } catch { }
        #expect(base.recordedRequests().count == 1)
    }

    @Test func aKeyLookupFinishingAfterRevocationIsDiscarded() async {
        let boundary = WindowsSessionBoundary(generation: 3)
        let store = DelayedFixtureSecretStore()
        let guarded = WindowsSessionSecrets(boundary: boundary, store: store)
        let ref = SecretRef(name: "synthetic")
        let lookup = Task { try await guarded.secret(for: ref) }
        await store.waitForRead()
        boundary.revoke()
        await store.finishRead()
        do {
            _ = try await lookup.value
            Issue.record("Revoked provider build received a delayed credential")
        } catch { }
        do {
            _ = try await guarded.secret(for: ref)
            Issue.record("Revoked provider build consulted a new credential")
        } catch { }
        #expect(await store.readCount == 1)
    }
}

/// A deterministic, paused credential read; no real store is accessed.
private actor DelayedFixtureSecretStore: SecretStore {
    private(set) var readCount = 0
    private var completion: CheckedContinuation<Secret?, Never>?
    private var started: CheckedContinuation<Void, Never>?

    func secret(for ref: SecretRef) async throws -> Secret? {
        readCount += 1
        return await withCheckedContinuation { continuation in
            completion = continuation
            started?.resume()
            started = nil
        }
    }

    func waitForRead() async {
        if readCount > 0 { return }
        await withCheckedContinuation { started = $0 }
    }

    func finishRead() {
        completion?.resume(returning: Secret("fixture-not-a-real-key"))
        completion = nil
    }

    func setSecret(_ secret: Secret, for ref: SecretRef) async throws {}
    func removeSecret(for ref: SecretRef) async throws {}
}
