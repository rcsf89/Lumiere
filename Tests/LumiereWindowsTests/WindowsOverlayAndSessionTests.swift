import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereRuntime
@testable import LumiereWindows

/// In-memory `SecretStore` stub for `ChainedSecretStore` tests.
private final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Secret] = [:]

    func secret(for ref: SecretRef) async throws -> Secret? {
        lock.withLock { values[ref.name] }
    }

    func setSecret(_ secret: Secret, for ref: SecretRef) async throws {
        lock.withLock { values[ref.name] = secret }
    }

    func removeSecret(for ref: SecretRef) async throws {
        lock.withLock { values[ref.name] = nil }
    }
}

@Suite("Native session action admission")
struct WindowsUIActionAdmissionTests {
    @Test("unknown and locked sessions reject work, and replacing a handler inherits no approval")
    func failClosed() {
        var gate = WindowsUIActionAdmission()
        let initialMode = gate.permits(.chooseReplyOutput(textOnly: true))
        #expect(!initialMode)
        let initialVoice = gate.permits(.invocationVoiceToggle)
        #expect(!initialVoice)
        let stopAllowed = gate.permits(.stopRequested)
        #expect(stopAllowed)
        let becameAvailable = gate.permits(.sessionAvailabilityChanged(true))
        #expect(becameAvailable)
        let admittedMode = gate.permits(.chooseReplyOutput(textOnly: false))
        #expect(admittedMode)
        let voiceWhenAvailable = gate.permits(.invocationVoiceToggle)
        #expect(voiceWhenAvailable)
        let becameUnavailable = gate.permits(.sessionAvailabilityChanged(false))
        #expect(becameUnavailable)
        let lockedMode = gate.permits(.chooseReplyOutput(textOnly: false))
        #expect(!lockedMode)
        let textWhenUnavailable = gate.permits(.invocationTextSubmitted("example"))
        #expect(!textWhenUnavailable)
        let quitAllowed = gate.permits(.quitRequested)
        #expect(quitAllowed)
        let availableAgain = gate.permits(.sessionAvailabilityChanged(true))
        #expect(availableAgain)
        gate = WindowsUIActionAdmission()
        let voiceAfterReset = gate.permits(.invocationVoiceToggle)
        #expect(!voiceAfterReset)
    }
}

@Suite("WindowsOverlay confirmations")
struct WindowsOverlayConfirmationTests {
    private func makeRequest(expiresIn interval: TimeInterval = 30) -> ConfirmationRequest {
        ConfirmationRequest(
            id: UUID(),
            summary: "test confirmation",
            risk: .medium,
            step: ActionStep(id: UUID(), action: .wait(milliseconds: 1), origin: .planner),
            expiresAt: Date().addingTimeInterval(interval)
        )
    }

    /// Waits until the request has registered its continuation (or ~1s
    /// elapses), so resolve/cancel never race the registration.
    private func waitForPending(_ overlay: WindowsOverlay) async {
        for _ in 0..<100 where overlay.pendingConfirmationCount == 0 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test("approved resolution returns true")
    func approved() async {
        let overlay = WindowsOverlay(headless: true)
        let request = makeRequest()
        let task = Task { await overlay.requestConfirmation(request) }
        await waitForPending(overlay)
        overlay.resolveConfirmation(id: request.id.uuidString, approved: true)
        #expect(await task.value == true)
    }

    @Test("denied resolution returns false")
    func denied() async {
        let overlay = WindowsOverlay(headless: true)
        let request = makeRequest()
        let task = Task { await overlay.requestConfirmation(request) }
        await waitForPending(overlay)
        overlay.resolveConfirmation(id: request.id.uuidString, approved: false)
        #expect(await task.value == false)
    }

    @Test("expiry resolves false automatically")
    func expires() async {
        let overlay = WindowsOverlay(headless: true)
        #expect(await overlay.requestConfirmation(makeRequest(expiresIn: 0.08)) == false)
    }

    @Test("task cancellation resolves false")
    func cancelled() async {
        let overlay = WindowsOverlay(headless: true)
        let task = Task { await overlay.requestConfirmation(makeRequest()) }
        await waitForPending(overlay)
        task.cancel()
        #expect(await task.value == false)
    }

    @Test("A request already cancelled or expired never registers")
    func neverRegistersAfterCancellationOrExpiry() async {
        let overlay = WindowsOverlay(headless: true)
        let request = makeRequest()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await overlay.requestConfirmation(request)
        }
        #expect(await task.value == false)
        #expect(await overlay.requestConfirmation(makeRequest(expiresIn: -1)) == false)
        #expect(overlay.pendingConfirmationCount == 0)
    }

    @Test("Only the current question can be dismissed, and unrelated presentation cannot approve it")
    func questionsDoNotReplaceEachOther() async {
        let overlay = WindowsOverlay(headless: true)
        let first = makeRequest(), next = makeRequest()
        let a = Task { await overlay.requestConfirmation(first) }
        await waitForPending(overlay)
        #expect(await overlay.requestConfirmation(first) == false)
        #expect(await overlay.requestConfirmation(next) == false)
        overlay.resolveConfirmation(id: next.id.uuidString, approved: true)
        await overlay.dismissConfirmation(id: next.id)
        await overlay.showCompletedTurn()
        await overlay.hide()
        #expect(overlay.pendingConfirmationCount == 1)
        overlay.resolveConfirmation(id: first.id.uuidString, approved: true)
        #expect(await a.value == true)

        let b = Task { await overlay.requestConfirmation(next) }
        await waitForPending(overlay)
        await overlay.dismissConfirmation(id: first.id)
        #expect(overlay.pendingConfirmationCount == 1)
        await overlay.dismissConfirmation(id: next.id)
        #expect(await b.value == false)
        #expect(overlay.pendingConfirmationCount == 0)
    }

    @Test("inviteSpokenAnswer buffers before confirmation, yields to hint, and clears")
    func spokenAnswerInvitation() async {
        let overlay = WindowsOverlay(headless: true)
        let request = makeRequest()
        await overlay.inviteSpokenAnswer("Diga confirmar ou cancelar", to: request.id)
        #expect(overlay.presentedHint == nil)

        let task = Task { await overlay.requestConfirmation(request) }
        await waitForPending(overlay)
        #expect(overlay.presentedHint == "Diga confirmar ou cancelar")

        await overlay.showConfirmationHint("Segure o atalho e diga pode mandar")
        #expect(overlay.presentedHint == "Segure o atalho e diga pode mandar")

        await overlay.inviteSpokenAnswer(nil, to: request.id)
        overlay.resolveConfirmation(id: request.id.uuidString, approved: true)
        #expect(await task.value == true)
        #expect(overlay.presentedHint == nil)
    }

    @Test("revoke resolves pending false, refuses registration while unavailable, and resume re-admits")
    func revokeAndResume() async {
        let overlay = WindowsOverlay(headless: true)
        let request = makeRequest()
        let task = Task { await overlay.requestConfirmation(request) }
        await waitForPending(overlay)
        #expect(overlay.pendingConfirmationCount == 1)

        overlay.revokePendingConfirmations()
        #expect(await task.value == false)
        #expect(overlay.pendingConfirmationCount == 0)
        #expect(overlay.presentedHint == nil)

        // A late approve for the revoked id is a no-op, and a new question
        // refuses to register while the session is unavailable.
        overlay.resolveConfirmation(id: request.id.uuidString, approved: true)
        #expect(await overlay.requestConfirmation(makeRequest()) == false)
        #expect(overlay.pendingConfirmationCount == 0)

        // Revoking again is idempotent; coming back re-admits new questions,
        // which still resolve normally.
        overlay.revokePendingConfirmations()
        overlay.sessionAvailabilityChanged(true)
        let next = makeRequest()
        let resumed = Task { await overlay.requestConfirmation(next) }
        await waitForPending(overlay)
        overlay.resolveConfirmation(id: next.id.uuidString, approved: true)
        #expect(await resumed.value == true)
    }

    @Test("sessionAvailabilityChanged(false) revokes, and (true) while available keeps the pending question")
    func availabilityTransitions() async {
        let overlay = WindowsOverlay(headless: true)
        let first = makeRequest()
        let a = Task { await overlay.requestConfirmation(first) }
        await waitForPending(overlay)
        // Already available: no epoch bump, the pending question survives.
        overlay.sessionAvailabilityChanged(true)
        overlay.resolveConfirmation(id: first.id.uuidString, approved: true)
        #expect(await a.value == true)

        let second = makeRequest()
        let b = Task { await overlay.requestConfirmation(second) }
        await waitForPending(overlay)
        overlay.sessionAvailabilityChanged(false)
        #expect(await b.value == false)
        #expect(overlay.pendingConfirmationCount == 0)
        // Decline after the revoke cannot resurrect or re-resolve it.
        overlay.resolveConfirmation(id: second.id.uuidString, approved: false)
        #expect(overlay.pendingConfirmationCount == 0)
        overlay.sessionAvailabilityChanged(true)
    }
}

@Suite("ChainedSecretStore")
struct ChainedSecretStoreTests {
    /// `provider.openai.apiKey` maps to `OPENAI_API_KEY` in EnvironmentSecretStore.
    private let ref = SecretRef(name: "provider.openai.apiKey")

    @Test("primary wins over fallback")
    func primaryWins() async throws {
        let primary = InMemorySecretStore()
        let fallback = EnvironmentSecretStore(environment: ["OPENAI_API_KEY": "env-secret"])
        let store = ChainedSecretStore(primary: primary, fallback: fallback)
        try await primary.setSecret(Secret("primary-secret"), for: ref)
        #expect(try await store.secret(for: ref)?.reveal() == "primary-secret")
    }

    @Test("falls back when primary has no value")
    func fallsBack() async throws {
        let primary = InMemorySecretStore()
        let fallback = EnvironmentSecretStore(environment: ["OPENAI_API_KEY": "env-secret"])
        let store = ChainedSecretStore(primary: primary, fallback: fallback)
        #expect(try await store.secret(for: ref)?.reveal() == "env-secret")
    }

    @Test("writes always go to the primary store")
    func writesGoToPrimary() async throws {
        let primary = InMemorySecretStore()
        let fallback = EnvironmentSecretStore(environment: ["OPENAI_API_KEY": "env-secret"])
        let store = ChainedSecretStore(primary: primary, fallback: fallback)
        try await store.setSecret(Secret("written"), for: ref)
        #expect(try await primary.secret(for: ref)?.reveal() == "written")
        // Primary now shadows the fallback value.
        #expect(try await store.secret(for: ref)?.reveal() == "written")
    }

    @Test("removeSecret succeeds even with a read-only fallback")
    func removeWithReadOnlyFallback() async throws {
        let primary = InMemorySecretStore()
        let fallback = EnvironmentSecretStore(environment: ["OPENAI_API_KEY": "env-secret"])
        let store = ChainedSecretStore(primary: primary, fallback: fallback)
        try await primary.setSecret(Secret("temporary"), for: ref)
        try await store.removeSecret(for: ref)
        #expect(try await primary.secret(for: ref) == nil)
        // The env fallback still answers for its own mapped variable.
        #expect(try await store.secret(for: ref)?.reveal() == "env-secret")
    }
}

@Suite("WindowsSessionAssembly")
struct WindowsSessionAssemblyTests {
    @Test("headless assembly starts and stops cleanly", .timeLimit(.minutes(2)))
    func startAndStop() async {
        let assembly = WindowsSessionAssembly()
        await assembly.start()
        await assembly.stop()
    }

    @Test("unavailable fence retires synchronously; unlock alone builds nothing", .timeLimit(.minutes(2)))
    func sessionAvailabilityFence() async {
        let assembly = WindowsSessionAssembly()
        #expect(assembly.isSessionAvailable)
        #expect(assembly.screen == nil)

        // Fence with nothing built: no coordinator is created for the lock,
        // and gated entry points stay gated until availability returns.
        assembly.sessionBecameUnavailable()
        #expect(!assembly.isSessionAvailable)
        await assembly.start()
        await assembly.submitText("Olá")
        await assembly.startListening()
        #expect(assembly.screen == nil)
        #expect(await assembly.canPresentTraining() == false)

        // Unlock only clears the gate; it does not start/ensure a session.
        assembly.sessionBecameAvailable()
        #expect(assembly.isSessionAvailable)
        #expect(assembly.screen == nil)

        // The next explicit invocation builds afresh.
        await assembly.start()
        #expect(assembly.screen != nil)

        // A pending confirmation is revoked by the fence, resolving denied.
        let overlay = assembly.uiOverlay
        #expect(overlay != nil)
        if let overlay {
            let request = ConfirmationRequest(
                id: UUID(),
                summary: "test confirmation",
                risk: .medium,
                step: ActionStep(id: UUID(), action: .wait(milliseconds: 1), origin: .planner),
                expiresAt: Date().addingTimeInterval(30)
            )
            let pending = Task { await overlay.requestConfirmation(request) }
            for _ in 0..<100 where overlay.pendingConfirmationCount == 0 {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            #expect(overlay.pendingConfirmationCount == 1)
            assembly.sessionBecameUnavailable()
            #expect(await pending.value == false)
            #expect(overlay.pendingConfirmationCount == 0)
        } else {
            assembly.sessionBecameUnavailable()
        }

        // Retired synchronously, before the async coordinator shutdown ends;
        // gated work cannot recreate it while unavailable.
        #expect(!assembly.isSessionAvailable)
        #expect(assembly.screen == nil)
        await assembly.submitText("Olá")
        await assembly.startListening()
        #expect(assembly.screen == nil)

        assembly.sessionBecameAvailable()
        #expect(assembly.screen == nil)
        // Explicit start after unlock rebuilds once the retired coordinator
        // has finished stopping.
        for _ in 0..<100 where assembly.screen == nil {
            await assembly.start()
            if assembly.screen == nil {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        #expect(assembly.screen != nil)

        // Unlock re-admitted new confirmations on the retained overlay; the
        // revoked one above stays revoked.
        if let overlay {
            let request = ConfirmationRequest(
                id: UUID(),
                summary: "test confirmation",
                risk: .medium,
                step: ActionStep(id: UUID(), action: .wait(milliseconds: 1), origin: .planner),
                expiresAt: Date().addingTimeInterval(30)
            )
            let pending = Task { await overlay.requestConfirmation(request) }
            for _ in 0..<100 where overlay.pendingConfirmationCount == 0 {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            #expect(overlay.pendingConfirmationCount == 1)
            overlay.resolveConfirmation(id: request.id.uuidString, approved: true)
            #expect(await pending.value == true)
        }
        await assembly.stop()
    }
}

@Suite("WindowsSessionAssembly settings")
struct WindowsSessionAssemblySettingsTests {
    /// Isolated assembly: temporary providers.json + in-memory secrets, so
    /// tests never touch the real user config or Credential Manager.
    private func makeAssembly() throws -> (WindowsSessionAssembly, ConfigurationStore, InMemorySecretStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumiere-win-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigurationStore(fileURL: dir.appendingPathComponent("providers.json"))
        let secrets = InMemorySecretStore()
        let assembly = WindowsSessionAssembly(secrets: secrets, configurationStore: store)
        return (assembly, store, secrets, dir)
    }

    private func settingsObject(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    private func settingsJSON(
        providerType: String,
        baseURL: String,
        model: String,
        apiKey: String = "",
        shareForDecision: Bool? = nil,
        personalWords: String? = nil,
        catalogRequestID: String? = nil
    ) -> String {
        var object: [String: Any] = [
            "providerType": providerType,
            "sessionProviderPolicy": "configured",
            "baseURL": baseURL,
            "model": model,
            "apiKey": apiKey,
            "sttEnabled": false,
            "sttModel": "",
            "silentMode": false,
        ]
        if let shareForDecision { object["shareForDecision"] = shareForDecision }
        if let personalWords { object["personalWords"] = personalWords }
        if let catalogRequestID { object["catalogRequestID"] = catalogRequestID }
        let data = try! JSONSerialization.data(withJSONObject: object)
        return String(data: data, encoding: .utf8)!
    }

    @Test("fresh Windows installations do not inherit Lumiere configuration or credential service")
    func workspaceDoesNotReuseUpstreamAccounts() {
        let path = ConfigurationStore.defaultURL
        #expect(path.lastPathComponent == "providers.json")
        #expect(path.deletingLastPathComponent().lastPathComponent == "Lumiere")
        #expect(WindowsCredentialStore().service == "dev.lumiere.secrets")
    }

    @Test("empty config has no remote provider, endpoint, model or saved key")
    func emptyConfigHasNoProvider() async throws {
        let (assembly, _, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = settingsObject(await assembly.settingsStateJSON())
        #expect(state["providerType"] as? String == "none")
        #expect(state["sessionProviderPolicy"] as? String == "localOnly")
        #expect(state["supportsVision"] as? Bool == false)
        #expect(state["baseURL"] as? String == "")
        #expect(state["model"] as? String == "")
        #expect(state["hasApiKey"] as? Bool == false)
    }

    @Test("sending a greeting with no configured provider does not terminate the session", .timeLimit(.minutes(2)))
    func submitGreetingWithoutProvider() async throws {
        let (assembly, _, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(await assembly.hasEnabledProviders() == false)
        await assembly.submitText("Olá")
        await assembly.stop()
    }
    @Test("offline choice ignores stale form fields and disables all configured roles")
    func choosingNoneDeactivatesEveryProvider() async throws {
        let (assembly, store, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assembly.applySettings(json: settingsJSON(providerType: "QuebraGalho", baseURL: "https://example.invalid", model: "fixture"))
        #expect(try store.load().providers.contains { $0.enabled })
        await assembly.applySettings(json: #"{"providerType":"none","model":"old","apiKey":"unused","sttEnabled":true,"sttModel":"old"}"#)
        #expect(try store.load().providers.allSatisfy { !$0.enabled })
        let state = settingsObject(await assembly.settingsStateJSON())
        #expect(state["providerType"] as? String == "none")
        #expect(state["hasApiKey"] as? Bool == false)
    }

    @Test("an unknown selection never falls back to a cloud backend")
    func unknownProviderCannotBeSaved() async throws {
        let (assembly, _, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assembly.applySettings(json: settingsJSON(providerType: "unknown", baseURL: "https://example.invalid", model: "fixture"))
        #expect(await !assembly.hasEnabledProviders())
    }

    @Test("local preset persists explicit vision but disables previous cloud and transcription")
    func localSelectionIsExclusiveAndRoundTrips() async throws {
        let (assembly, store, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        try store.save(ProvidersConfiguration(providers: [.openAI(), .openAISpeechToText(enabled: true)],
                                              sessionProviderPolicy: .configured))
        await assembly.applySettings(json: #"{"sessionProviderPolicy":"localOnly","providerType":"lmstudio","baseURL":"http://localhost:1234/v1","model":"installed","supportsVision":true}"#)
        let saved = try store.load()
        #expect(saved.sessionProviderPolicy == .localOnly)
        #expect(saved.providers.filter(\.enabled).map(\.id.rawValue) == ["lmstudio"])
        let state = settingsObject(await assembly.settingsStateJSON())
        #expect(state["sessionProviderPolicy"] as? String == "localOnly")
        #expect(state["providerType"] as? String == "lmstudio")
        #expect(state["baseURL"] as? String == "http://127.0.0.1:1234/v1")
        #expect(state["sttEnabled"] as? Bool == false)
        #expect(state["hasApiKey"] as? Bool == false)
        #expect(state["supportsVision"] as? Bool == true)
    }

    @Test("the same guard for saving and testing rejects secrets, relayed models and nonlocal URLs")
    func rejectsNonLocalInputsBeforeAnyTest() {
        let base: [String: Any] = ["providerType": "ollama", "model": "installed"]
        #expect(WindowsSessionAssembly.localEntry(from: base)?.capabilities.contains(.imageInput) == false)
        for (k,v) in [("baseURL", "https://remote.invalid/v1"), ("apiKey", "unused"), ("hasApiKey", "true"),
                      ("sttEnabled", "true"), ("model", "a:cloud"), ("model", ""), ("providerType", "gemini")] {
            var form = base
            form[k] = v
            #expect(WindowsSessionAssembly.localEntry(from: form) == nil)
        }
        #expect(!WindowsSessionAssembly.permitsExternalTest(draft: .configured, saved: .localOnly))
        #expect(!WindowsSessionAssembly.permitsExternalTest(draft: .configured, saved: nil))
        #expect(!WindowsSessionAssembly.permitsExternalTest(draft: .localOnly, saved: .configured))
        #expect(WindowsSessionAssembly.permitsExternalTest(draft: .configured, saved: .configured))
    }

    @Test("a missing or unknown policy in the form does not enable a cloud service")
    func noImplicitConfiguredMode() async throws {
        let (assembly, store, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assembly.applySettings(json: #"{"providerType":"gemini","model":"example"}"#)
        #expect(try store.loadIfPresent() == nil)
        await assembly.applySettings(json: #"{"providerType":"gemini","model":"example","sessionProviderPolicy":"typo"}"#)
        #expect(try store.loadIfPresent() == nil)
    }

    @Test("applySettings persists the QuebraGalho preset and its key")
    func applyQuebraGalho() async throws {
        let (assembly, store, secrets, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assembly.applySettings(json: settingsJSON(
            providerType: "QuebraGalho",
            baseURL: "https://api.quebragalho.dev/v1",
            model: "muse-ember-1.1",
            apiKey: "qg-test-key"
        ))
        let configuration = try store.load()
        let provider = configuration.providers.first { $0.id.rawValue == "quebragalho" }
        #expect(provider != nil)
        #expect(provider?.type == .openAICompatible)
        #expect(provider?.baseURL?.absoluteString == "https://api.quebragalho.dev/v1")
        let ref = try #require(provider?.secretRef)
        #expect(ConfigurationValidator.isValidSecretRef(ref))
        #expect(try await secrets.secret(for: ref)?.reveal() == "qg-test-key")
        // No leftover generic "primary" entry next to the preset.
        #expect(configuration.providers.first { $0.id.rawValue == "primary" } == nil)

        let state = settingsObject(await assembly.settingsStateJSON())
        #expect(state["providerType"] as? String == "QuebraGalho")
        #expect(state["hasApiKey"] as? Bool == true)
    }

    @Test("applySettings switches from QuebraGalho to QuebraGalho (Anthropic) cleanly")
    func applyQuebraGalhoAnthropic() async throws {
        let (assembly, store, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assembly.applySettings(json: settingsJSON(
            providerType: "QuebraGalho",
            baseURL: "https://api.quebragalho.dev/v1",
            model: "muse-ember-1.1",
            apiKey: "qg-test-key"
        ))
        await assembly.applySettings(json: settingsJSON(
            providerType: "QuebraGalho (Anthropic)",
            baseURL: "https://api.quebragalho.dev",
            model: "muse-ember-1.1",
            apiKey: "qg-anthropic-key"
        ))
        let configuration = try store.load()
        #expect(configuration.providers.first { $0.id.rawValue == "quebragalho" } == nil)
        let provider = configuration.providers.first { $0.id.rawValue == "quebragalho-anthropic" }
        #expect(provider != nil)
        #expect(provider?.type == .anthropic)
        #expect(provider?.baseURL?.absoluteString == "https://api.quebragalho.dev")
        #expect(provider?.secretRef != nil)

        let state = settingsObject(await assembly.settingsStateJSON())
        #expect(state["providerType"] as? String == "QuebraGalho (Anthropic)")
        #expect(state["hasApiKey"] as? Bool == true)
    }

    @Test("applySettings supports OpenCode balance and Go plans with shared decision entry")
    func applyOpenCodeAndSharedDecision() async throws {
        let (assembly, store, secrets, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assembly.applySettings(json: settingsJSON(
            providerType: "OpenCode",
            baseURL: "https://opencode.ai/inference/anthropic",
            model: "claude-haiku-5-5",
            apiKey: "oc-test-key",
            shareForDecision: true
        ))
        var configuration = try store.load()
        let text = configuration.providers.first { $0.id.rawValue == "opencode" }
        let decision = configuration.providers.first { $0.id.rawValue == "opencode-decision" }
        #expect(text?.openCodePlan == .balance)
        #expect(text?.type == .anthropic)
        #expect(decision?.openCodePlan == .balance)
        let ref = try #require(text?.secretRef)
        #expect(decision?.secretRef == ref)
        #expect(try await secrets.secret(for: ref)?.reveal() == "oc-test-key")

        // Switching to Go without an explicit catalog selection is refused.
        await assembly.applySettings(json: settingsJSON(
            providerType: "OpenCode (Plano Go)",
            baseURL: "https://opencode.ai/inference/go/anthropic",
            model: "gpt-5-mini",
            shareForDecision: true
        ))
        configuration = try store.load()
        #expect(configuration.providers.first { $0.id.rawValue == "opencode" }?.openCodePlan == .balance)

        // Switch to Go plan after selecting from the explicit Go catalog: `fitted()` moves text to chat completions.
        assembly.seedGoCatalogForTesting(
            requestID: "1",
            models: [ProviderModelInfo(id: "gpt-5-mini", textRoute: .chatCompletions)]
        )
        await assembly.applySettings(json: settingsJSON(
            providerType: "OpenCode (Plano Go)",
            baseURL: "https://opencode.ai/inference/go/anthropic",
            model: "gpt-5-mini",
            shareForDecision: true,
            catalogRequestID: "1"
        ))
        configuration = try store.load()
        let goText = configuration.providers.first { $0.id.rawValue == "opencode" }
        let goDecision = configuration.providers.first { $0.id.rawValue == "opencode-decision" }
        #expect(goText?.openCodePlan == .go)
        #expect(goText?.type == .openAICompatible)
        #expect(goText?.baseURL?.absoluteString == "https://opencode.ai/inference/go/openai/v1")
        #expect(goDecision?.openCodePlan == .go)

        let state = settingsObject(await assembly.settingsStateJSON())
        #expect(state["providerType"] as? String == "OpenCode (Plano Go)")
        #expect(state["shareForDecision"] as? Bool == true)
        #expect(state["hasApiKey"] as? Bool == true)

        // Replacing a key is a new account/entitlement decision. A previously saved
        // model is not proof of the new key's access to the Go catalog.
        await assembly.applySettings(json: settingsJSON(
            providerType: "OpenCode (Plano Go)",
            baseURL: "https://opencode.ai/inference/go/openai/v1",
            model: "gpt-5-mini",
            apiKey: "replacement-test-value",
            shareForDecision: true
        ))
        let afterUnverifiedKey = try store.load()
        let unchanged = try #require(afterUnverifiedKey.providers.first { $0.id.rawValue == "opencode" })
        #expect(unchanged.secretRef == goText?.secretRef)
        #expect(unchanged.model == "gpt-5-mini")
        #expect(try await secrets.secret(for: ref)?.reveal() == "oc-test-key")

        // Keeping the existing key in the form after saving is harmless:
        // it must not rotate the stored key or demand another catalog request.
        await assembly.applySettings(json: settingsJSON(
            providerType: "OpenCode (Plano Go)",
            baseURL: "https://opencode.ai/inference/go/openai/v1",
            model: "gpt-5-mini",
            apiKey: "oc-test-key",
            shareForDecision: true
        ))
        let sameKey = try #require(try store.load().providers.first { $0.id.rawValue == "opencode" })
        #expect(sameKey.secretRef == goText?.secretRef)

        // Turning off `shareForDecision` removes the paired decision entry.
        await assembly.applySettings(json: settingsJSON(
            providerType: "OpenCode (Plano Go)",
            baseURL: "https://opencode.ai/inference/go/anthropic",
            model: "gpt-5-mini",
            shareForDecision: false
        ))
        configuration = try store.load()
        #expect(configuration.providers.first { $0.id.rawValue == "opencode-decision" } == nil)
    }

    @Test("OpenCode can share a saved reference between built-in plans, never across origins")
    func sharedOpenCodeOriginOnly() {
        let reference = SecretRef(name: "synthetic-open-code-slot")
        var balance = ConfiguredProvider.openCode(model: "test-model").paid(by: .balance)
        balance.secretRef = reference
        let config = ProvidersConfiguration(providers: [balance], sessionProviderPolicy: .configured)
        var go = ConfiguredProvider.openCode(model: "test-model").paid(by: .go)
        go.secretRef = nil
        #expect(WindowsSessionAssembly.savedReference(for: go, in: config) == reference)
        for endpoint in ["https://other.invalid/inference/go/anthropic", "https://opencode.ai:8443/inference/go/anthropic", "http://opencode.ai/inference/go/anthropic"] {
            go.baseURL = URL(string: endpoint)
            #expect(WindowsSessionAssembly.savedReference(for: go, in: config) == nil)
        }
    }

    @Test("changing the saved origin needs a new key and never rebinds the older credential")
    func originChangeRequiresFreshKey() async throws {
        let (assembly, store, secrets, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = "https://first.example/v1", second = "https://second.example/v1"
        await assembly.applySettings(json: settingsJSON(providerType: "openAICompatible", baseURL: first, model: "fixture", apiKey: "first-value"))
        let oldConfig = try store.load()
        let old = try #require(oldConfig.providers.first)
        let oldRef = try #require(old.secretRef)
        var changed = old
        changed.baseURL = URL(string: second)
        #expect(WindowsSessionAssembly.savedReference(for: changed, in: oldConfig) == nil)
        #expect(WindowsSessionAssembly.savedReference(for: old, in: oldConfig) == oldRef)
        await assembly.applySettings(json: settingsJSON(providerType: "openAICompatible", baseURL: second, model: "fixture"))
        #expect(try store.load() == oldConfig)
        await assembly.applySettings(json: settingsJSON(providerType: "openAICompatible", baseURL: second, model: "fixture", apiKey: "second-value"))
        let newRef = try #require(try store.load().providers.first?.secretRef)
        #expect(newRef != oldRef)
        #expect(try await secrets.secret(for: newRef)?.reveal() == "second-value")
        #expect(try await secrets.secret(for: oldRef)?.reveal() != "second-value")
    }

    @Test("a disabled second origin makes a saved ref ambiguous; a form flag is not its owner")
    func confusedSavedBindingIsRefused() {
        let original = ConfiguredProvider.openAI()
        var other = original
        other.id = ProviderID(rawValue: "other")
        other.enabled = false
        other.baseURL = URL(string: "https://different.example/v1")
        let config = ProvidersConfiguration(providers: [original, other])
        #expect(WindowsSessionAssembly.savedReference(for: original, in: config) == nil)
        var unknown = original
        unknown.id = ProviderID(rawValue: "unknown")
        #expect(WindowsSessionAssembly.savedReference(for: unknown, in: config) == nil)
    }

    @Test("sharing a credential with a different preset destination is rejected before storing anything")
    func rejectsCrossOriginDecision() async throws {
        let (assembly, store, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assembly.applySettings(json: settingsJSON(providerType: "QuebraGalho", baseURL: "https://elsewhere.example/v1",
                                    model: "fixture", apiKey: "fixture-key", shareForDecision: true))
        #expect(try store.loadIfPresent() == nil)
    }

    @Test("upstream transcript preferences cannot enable plaintext Windows transcript logging")
    func guiTranscriptLoggingIsDisabled() {
        #expect(!ShortcutTrace.transcripts.enabled)
    }

    @Test("applySettings persists personal words via shared PersonalWords store")
    func applyPersonalWords() async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.stringArray(forKey: PersonalWords.defaultsKey)
        defer {
            if let previous { defaults.set(previous, forKey: PersonalWords.defaultsKey) }
            else { defaults.removeObject(forKey: PersonalWords.defaultsKey) }
        }
        let (assembly, _, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assembly.applySettings(json: settingsJSON(
            providerType: "QuebraGalho",
            baseURL: "https://api.quebragalho.dev/v1",
            model: "muse-ember-1.1",
            personalWords: "GitHub, Lumiere, github"
        ))
        #expect(PersonalWords.load().words == ["GitHub", "Lumiere"])
        let state = settingsObject(await assembly.settingsStateJSON())
        #expect(state["personalWords"] as? String == "GitHub, Lumiere")
    }
}

@Suite("OpenAISpeechConfiguration prompt")
struct OpenAISpeechPromptTests {
    @Test("config options prompt feeds sttPrompt and empty stays nil")
    func promptFromConfig() {
        let withPrompt = ProviderConfig(
            id: ProviderID(rawValue: "stt"),
            kind: .speechToText,
            vendor: "openai",
            model: "whisper-1",
            priority: 1,
            options: ["prompt": "GitHub, Lumiere"]
        )
        #expect(OpenAISpeechConfiguration(config: withPrompt).sttPrompt == "GitHub, Lumiere")
        let blank = ProviderConfig(
            id: ProviderID(rawValue: "stt"),
            kind: .speechToText,
            vendor: "openai",
            model: "whisper-1",
            priority: 1,
            options: ["prompt": "   "]
        )
        #expect(OpenAISpeechConfiguration(config: blank).sttPrompt == nil)
    }
}
