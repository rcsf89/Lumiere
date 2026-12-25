import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereRuntime
import LumiereTestSupport
@testable import LumiereWindows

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
        #expect(throws: LumiereError.self) { try boundary.captureGate.ticket() }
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
        #expect(throws: LumiereError.self) { try old.captureGate.ticket() }
        #expect(!old.allowsCapture)
    }

    @Test func suspendedThenRevokedGateCannotBeResumedIntoCapture() throws {
        let boundary = WindowsSessionBoundary(generation: 5)
        #expect(boundary.activate(vision: true))
        let ticket = try boundary.captureGate.ticket()
        // The unavailable fence suspends the gate before revoking the
        // boundary; neither resume nor re-activation resurrects capture.
        boundary.captureGate.suspend()
        #expect(throws: LumiereError.self) { try boundary.captureGate.check(ticket) }
        boundary.revoke()
        boundary.captureGate.resume()
        #expect(throws: LumiereError.self) { try boundary.captureGate.ticket() }
        #expect(throws: LumiereError.self) { try boundary.captureGate.check(ticket) }
        #expect(!boundary.activate(vision: true))
        #expect(!boundary.allowsCapture)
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

    @Test func saveRevokesPendingConnectionTestAndRejectsLateKeyBeforeHTTP() async throws {
        var settings = WindowsSettingsTestState()
        let startedTest = settings.beginTest(generation: 1)
        let test = try #require(startedTest)
        let store = DelayedFixtureSecretStore()
        let guardedVault = WindowsSessionSecrets(boundary: test, store: store)
        let endpoint = try #require(URL(string: "https://fixture.invalid/models"))
        let transport = MockHTTPTransport()
        let guardedTransport = WindowsSessionTransport(boundary: test, base: transport)
        let lookup = Task {
            guard let secret = try await guardedVault.secret(for: SecretRef(name: "synthetic")) else {
                throw LumiereError.invalidInput("Fixture has no key")
            }
            return try await guardedTransport.send(HTTPRequest(url: endpoint,
                headers: ["Authorization": "Bearer \(secret.reveal())"]))
        }
        await store.waitForRead()
        // The user saves local mode while the external test is waiting on its key.
        let saveStarted = settings.beginSave()
        #expect(saveStarted)
        #expect(!settings.accepts(test))
        let blockedTest = settings.beginTest(generation: 2)
        #expect(blockedTest == nil)
        await store.finishRead()
        do {
            _ = try await lookup.value
            Issue.record("A revoked external connection test reached HTTP")
        } catch { }
        #expect(transport.recordedRequests().isEmpty)
        settings.endSave()
        #expect(!settings.accepts(test))
        #expect(!WindowsSessionAssembly.permitsExternalTest(draft: .configured, saved: .localOnly))
        let startedSuccessor = settings.beginTest(generation: 2)
        let successor = try #require(startedSuccessor)
        #expect(settings.accepts(successor))
        settings.finishTest(test)
        #expect(settings.accepts(successor))
    }

    @Test func supersededConnectionTestCannotPublishALateHTTPResponse() async throws {
        var settings = WindowsSettingsTestState()
        let startedOld = settings.beginTest(generation: 1)
        let old = try #require(startedOld)
        let endpoint = try #require(URL(string: "https://fixture.invalid/models"))
        let base = DelayedFixtureTransport()
        let transport = WindowsSessionTransport(boundary: old, base: base)
        let waiting = Task { try await transport.send(HTTPRequest(url: endpoint)) }
        await base.waitForRequest()
        // Another explicit test supersedes the first, even before a settings save.
        let startedReplacement = settings.beginTest(generation: 1)
        let replacement = try #require(startedReplacement)
        #expect(!settings.accepts(old))
        #expect(settings.accepts(replacement))
        await base.finishRequest()
        do {
            _ = try await waiting.value
            Issue.record("Late response escaped a revoked test")
        } catch { }
        #expect(await base.requestCount == 1) // Already delivered; not pretend-recalled.
        settings.finishTest(old)
        #expect(settings.accepts(replacement))
    }

    @Test func savedModeAlsoRevokesTheSpecialAuthStatusCommandBeforeLaunch() async throws {
        var settings = WindowsSettingsTestState()
        let startedOld = settings.beginTest(generation: 1)
        let old = try #require(startedOld)
        let runner = WindowsSettingsCommandRunner(boundary: old, base: NeverFixtureCommandRunner())
        let saveStarted = settings.beginSave()
        #expect(saveStarted)
        let result = await runner.run(executable: URL(fileURLWithPath: "fixture.exe"), arguments: ["auth", "status", "--json"],
                                      environment: [:], timeout: .seconds(1))
        #expect(result == nil)
        #expect(!settings.accepts(old))
        settings.endSave()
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

private actor DelayedFixtureTransport: HTTPTransport {
    private(set) var requestCount = 0
    private var completion: CheckedContinuation<HTTPResponse, Never>?
    private var started: CheckedContinuation<Void, Never>?

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requestCount += 1
        return await withCheckedContinuation { continuation in
            completion = continuation
            started?.resume()
            started = nil
        }
    }

    func waitForRequest() async {
        if requestCount > 0 { return }
        await withCheckedContinuation { started = $0 }
    }

    func finishRequest() {
        completion?.resume(returning: HTTPResponse(statusCode: 200))
        completion = nil
    }

    nonisolated func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private struct NeverFixtureCommandRunner: ClaudeCodeCommandRunner {
    func run(executable: URL, arguments: [String], environment: [String: String], timeout: Duration) async
        -> (status: Int32, output: Data)? {
        Issue.record("Revoked settings test launched an auth command")
        return nil
    }
}
