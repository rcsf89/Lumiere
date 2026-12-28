import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereRuntime
@testable import LumiereWindows

private actor SettingsTestSecretStore: SecretStore {
    private var storage: [SecretRef: Secret] = [:]
    private(set) var lookupCount = 0
    private(set) var mutationCount = 0

    func secret(for ref: SecretRef) async throws -> Secret? {
        lookupCount += 1
        return storage[ref]
    }

    func setSecret(_ secret: Secret, for ref: SecretRef) async throws {
        mutationCount += 1
        storage[ref] = secret
    }

    func removeSecret(for ref: SecretRef) async throws {
        mutationCount += 1
        storage.removeValue(forKey: ref)
    }
}

// These round-trips exercise production preferences in the QA profile. Do not let
// this suite's rejected-draft test race the successful save and its restoration.
@Suite("Windows Azure STT and Whisper Local settings", .serialized)
struct WindowsSpeechAndWhisperSettingsTests {
    private func makeAssembly(interfaceDefaults: UserDefaults = .standard,
                              whisperActivation: WindowsWhisperActivation? = nil) throws -> (WindowsSessionAssembly, ConfigurationStore, SettingsTestSecretStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumiere-win-speech-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigurationStore(fileURL: dir.appendingPathComponent("providers.json"))
        let secrets = SettingsTestSecretStore()
        let assembly = WindowsSessionAssembly(secrets: secrets, configurationStore: store,
                                              interfaceDefaults: interfaceDefaults, whisperActivation: whisperActivation)
        return (assembly, store, secrets, dir)
    }

    private func settingsObject(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    @Test func languageOnlySaveRoundTripsAllSevenCodesWithoutChangingProvidersOrSpeech() async throws {
        let suite = "WindowsInterfaceSettings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (assembly, store, vault, dir) = try makeAssembly(interfaceDefaults: defaults, whisperActivation: .disabled)
        defer { try? FileManager.default.removeItem(at: dir) }
        let restricted = ProvidersConfiguration(sessionProviderPolicy: .localOnly)
        try store.save(restricted)
        let bytes = try Data(contentsOf: store.fileURL)
        let ref = SecretRef(name: "synthetic-interface-only")
        try await vault.setSecret(Secret("fixture-only"), for: ref)
        let originalSpeech = SpeechLanguage.current()
        defaults.set(SpeechLanguage.english.rawValue, forKey: SpeechLanguage.defaultsKey)
        #expect(InterfaceLanguage.current(in: defaults).rawValue == "pt-PT")
        for (i, code) in ["en", "pt-PT", "es-ES", "fr-FR", "de-DE", "ja-JP", "zh-CN"].enumerated() {
            await assembly.applySettings(json: #"{"interfaceLanguage":"\#(code)","interfaceLanguageRequestID":"\#(i + 1)"}"#)
            // A second preferences handle and assembly read what a newly opened Settings uses.
            let restored = try #require(UserDefaults(suiteName: suite))
            #expect(InterfaceLanguage.current(in: restored).rawValue == code)
            #expect(try Data(contentsOf: store.fileURL) == bytes)
            #expect(SpeechLanguage.current() == originalSpeech)
            #expect(SpeechLanguage.current(in: restored) == .english)
        }
        #expect(await vault.lookupCount == 0)
        #expect(await vault.mutationCount == 1) // Only the explicit fixture above.
        let reopened = WindowsSessionAssembly(secrets: vault, configurationStore: store,
                                               interfaceDefaults: defaults, whisperActivation: .disabled)
        let snapshot = settingsObject(await reopened.settingsStateJSON())
        #expect(snapshot["interfaceLanguage"] as? String == "zh-CN")
        #expect(snapshot["speechLanguage"] as? String == originalSpeech.rawValue)
        #expect(snapshot["sessionProviderPolicy"] as? String == "localOnly")
        #expect(snapshot["azureSpeechSttEnabled"] as? Bool == false)
        #expect(try await vault.secret(for: ref) == Secret("fixture-only"))
    }

    @Test func invalidMissingAndStaleLanguageDraftsPreserveTheSavedChoice() async throws {
        let suite = "WindowsInvalidInterfaceSettings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (assembly, store, _, dir) = try makeAssembly(interfaceDefaults: defaults, whisperActivation: .disabled)
        defer { try? FileManager.default.removeItem(at: dir) }
        InterfaceLanguage.save(.japanese, in: defaults)
        let local = #"{"providerType":"none","sessionProviderPolicy":"localOnly"}"#
        await assembly.applySettings(json: local)
        let saved = try Data(contentsOf: store.fileURL)
        for draft in ["{}", #"{"interfaceLanguage":null}"#, #"{"interfaceLanguage":42}"#,
                      #"{"interfaceLanguage":"ja"}"#, #"{"interfaceLanguage":" fr-FR "}"#,
                      #"{"interfaceLanguage":"en","silentMode":true}"#,
                      #"{"providerType":"none","sessionProviderPolicy":"localOnly","interfaceLanguage":false}"#,
                      #"{"providerType":"broken","sessionProviderPolicy":"localOnly","interfaceLanguage":"fr-FR"}"#] {
            await assembly.applySettings(json: draft)
            #expect(InterfaceLanguage.current(in: defaults) == .japanese)
            #expect(try Data(contentsOf: store.fileURL) == saved)
        }
        let stale = WindowsExplicitActivationTicket(epoch: 1) { _ in false }
        await assembly.applySettings(json: #"{"interfaceLanguage":"en","interfaceLanguageRequestID":"10"}"#, admission: stale)
        #expect(InterfaceLanguage.current(in: defaults) == .japanese)
        for id in ["0", "00", "01", "-1", "+1", "1.0", "1e2", " 12", "18446744073709551616"] {
            let packet = #"{"interfaceLanguage":"fr-FR","interfaceLanguageRequestID":"\#(id)"}"#
            #expect(WindowsSessionAssembly.interfaceLanguageRequestID(in: packet) == nil)
            await assembly.applySettings(json: packet)
        }
        for packet in [#"{"interfaceLanguage":"en","interfaceLanguageRequestID":15}"#,
                       #"{"interfaceLanguage":"en","interfaceLanguageRequestID":true}"#,
                       #"{"interfaceLanguage":"en","interfaceLanguageRequestID":"15","providerType":"none"}"#] {
            #expect(WindowsSessionAssembly.interfaceLanguageRequestID(in: packet) == nil)
            await assembly.applySettings(json: packet)
        }
        await assembly.applySettings(json: #"{"interfaceLanguage":"de-DE","interfaceLanguageRequestID":"12"}"#)
        await assembly.applySettings(json: #"{"interfaceLanguage":"en","interfaceLanguageRequestID":"11"}"#)
        // Missing/stale acknowledgements and whole settings forms cannot roll back a later selection.
        await assembly.applySettings(json: #"{"providerType":"none","sessionProviderPolicy":"localOnly","interfaceLanguage":"en"}"#)
        #expect(InterfaceLanguage.current(in: defaults) == .german)
        #expect(try store.load().sessionProviderPolicy == .localOnly)
    }

    @Test func nativeLanguageOrderAcknowledgesOnlyTheLatestDurableValue() {
        let order = WindowsInterfaceLanguageOrder(initial: .french)
        #expect(!order.note(0) && order.note(10) && !order.note(10))
        order.serializePersistence {
            // Simulate a later native gesture arriving while an earlier worker is
            // waiting for its disk sync; admitting it must not wait for the worker.
            #expect(order.note(12) && !order.isCurrent(10))
            #expect(!order.confirm(10, language: .english))
            #expect(order.confirmed == .french)
        }
        #expect(order.isCurrent(12) && order.confirm(12, language: .japanese))
        #expect(order.confirmed == .japanese && !order.note(11))
    }

    @Test func azureSpeechSttTogglePersistsAndDefaultsToFalse() throws {
        let suite = "AzureSttPreferenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(!WindowsAzureSpeechPreference.isSttEnabled(defaults: defaults))
        WindowsAzureSpeechPreference.setSttEnabled(true, defaults: defaults)
        #expect(WindowsAzureSpeechPreference.isSttEnabled(defaults: defaults))
        WindowsAzureSpeechPreference.setSttEnabled(false, defaults: defaults)
        #expect(!WindowsAzureSpeechPreference.isSttEnabled(defaults: defaults))
    }

    @Test func whisperModelProfileAndLocalPreferencePersistWithoutProbingDisk() throws {
        let suite = "WhisperLocalPreferenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(WindowsWhisperModelProfile.from(rawOrDefault: "") == .base)
        #expect(WindowsWhisperModelProfile.from(rawOrDefault: "unknown.bin") == .base)
        #expect(WindowsWhisperModelProfile.from(rawOrDefault: "ggml-small-q5_1.bin") == .smallQ5)
        #expect(WindowsWhisperModelProfile.from(rawOrDefault: "  ggml-large-v3-turbo-q5_0.bin  ") == .largeV3TurboQ5)
        #expect(WindowsWhisperModelProfile.base.estimatedDiskMB == 155)
        #expect(WindowsWhisperModelProfile.smallQ5.estimatedDiskMB == 195)
        #expect(WindowsWhisperModelProfile.largeV3TurboQ5.estimatedDiskMB == 560)

        #expect(WindowsWhisperLocalPreference.modelProfile(defaults: defaults) == .base)
        #expect(WindowsWhisperLocalPreference.modelDirectory(defaults: defaults).isEmpty)

        WindowsWhisperLocalPreference.setModelProfile(.smallQ5, defaults: defaults)
        WindowsWhisperLocalPreference.setModelDirectory("  model-hint  ", defaults: defaults)
        #expect(WindowsWhisperLocalPreference.modelProfile(defaults: defaults) == .smallQ5)
        #expect(WindowsWhisperLocalPreference.modelDirectory(defaults: defaults) == "model-hint")


    }

    @Test func rejectedModelCannotEnableAzureOrReplaceItsKey() async throws {
        let (assembly, store, vault, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }
        let previous = WindowsAzureSpeechBinding(tts: false, stt: false, region: "francecentral",
            voice: .ptPTRaquel, secretRef: .init(name: "az100000000000000001"))
        var config = ProvidersConfiguration(sessionProviderPolicy: .configured)
        config.windowsAzureSpeech = previous
        try store.save(config)
        let ref = try #require(previous.secretRef)
        try await vault.setSecret(Secret("old-test-only"), for: ref)
        let draft: [String: Any] = ["providerType": "invalid-provider", "sessionProviderPolicy": "configured",
            "azureSpeechEnabled": true, "azureSpeechSttEnabled": true, "azureSpeechKey": "new-test-only"]
        await assembly.applySettings(json: String(decoding: try JSONSerialization.data(withJSONObject: draft), as: UTF8.self))
        #expect(try store.load().windowsAzureSpeech == previous)
        #expect(try await vault.secret(for: ref) == Secret("old-test-only"))
    }

    @Test func settingsReportsEffectivePolicyWithoutOverwritingAnUnreadableConfiguration() async throws {
        let (assembly, store, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = WindowsSessionAssembly.providerSettingsSnapshot(store)
        #expect(first.state == .notConfigured && first.configuration.sessionProviderPolicy == .localOnly)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))

        try store.save(ProvidersConfiguration(sessionProviderPolicy: .configured))
        #expect(WindowsSessionAssembly.providerSettingsSnapshot(store).configuration.sessionProviderPolicy == .configured)
        let damaged = Data(#"{"sessionProviderPolicy":"configured","providers":["#.utf8)
        try damaged.write(to: store.fileURL)
        let state = settingsObject(await assembly.settingsStateJSON())
        #expect(state["configurationReadState"] as? String == "unavailable")
        // No coordinator was installed: the fallback must not manufacture a claim
        // about an active session. Never test a real provider to inspect this state.
        #expect(state["currentSessionProviderPolicy"] == nil)
        #expect(state["sessionProviderPolicy"] as? String == "localOnly")
        #expect(state["providerType"] as? String == "none")
        #expect(state["allowRemoteVision"] as? Bool == false)
        #expect(state["azureSpeechEnabled"] as? Bool == false)
        #expect(state["azureSpeechSttEnabled"] as? Bool == false)
        #expect(state["azureSpeechHasKey"] as? Bool == false)
        #expect(try Data(contentsOf: store.fileURL) == damaged)
        await assembly.applySettings(json: #"{"providerType":"none","sessionProviderPolicy":"configured"}"#)
        #expect(try Data(contentsOf: store.fileURL) == damaged)
    }

    @Test func settingsJSONRoundTripAndLocalOnlyGating() async throws {
        let (assembly, assemblyConfiguration, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }

        let previousStt = WindowsAzureSpeechPreference.isSttEnabled()
        let previousTts = WindowsAzureSpeechPreference.isEnabled()
        let previousRegion = WindowsAzureSpeechPreference.region()
        let previousVoice = WindowsAzureSpeechPreference.voice()
        let previousProfile = WindowsWhisperLocalPreference.modelProfile()
        let previousDir = WindowsWhisperLocalPreference.modelDirectory()
        defer {
            WindowsAzureSpeechPreference.setSttEnabled(previousStt)
            WindowsAzureSpeechPreference.save(enabled: previousTts, region: previousRegion, voice: previousVoice)
            WindowsWhisperLocalPreference.setModelProfile(previousProfile)
            WindowsWhisperLocalPreference.setModelDirectory(previousDir)
        }

        // The only approved Whisper selection is the packaged multilingual base.
        // No real model, endpoint, credential store or microphone is required.
        let configuredPayload: [String: Any] = [
            "providerType": "none",
            "sessionProviderPolicy": "configured",
            "azureSpeechEnabled": false,
            "azureSpeechSttEnabled": true,
            "azureSpeechRegion": "francecentral",
            "azureSpeechKey": "test-f0-key-value",
            "azureSpeechVoice": AzureNeuralVoice.ptPTRaquel.rawValue,
            "whisperModelProfile": WindowsWhisperModelProfile.base.rawValue,
            "whisperModelDirectory": "",
        ]
        let configuredData = try JSONSerialization.data(withJSONObject: configuredPayload)
        await assembly.applySettings(json: String(decoding: configuredData, as: UTF8.self))

        let state1 = settingsObject(await assembly.settingsStateJSON())
        #expect(state1["azureSpeechSttEnabled"] as? Bool == true)
        #expect(state1["configurationReadState"] as? String == "loaded")
        #expect(state1["sessionProviderPolicy"] as? String == "configured")
        #expect(state1["whisperModelProfile"] as? String == WindowsWhisperModelProfile.base.rawValue)
        #expect(state1["whisperModelDirectory"] as? String == "")
        #expect(state1["whisperModelDetected"] == nil)

        // Unsupported profile and external directory are each independently rejected
        // before any provider policy or configuration bytes can be changed.
        let savedBytes = try Data(contentsOf: assemblyConfiguration.fileURL)
        for (profile, directory) in [(WindowsWhisperModelProfile.largeV3TurboQ5.rawValue, ""),
                                    (WindowsWhisperModelProfile.base.rawValue, "outside-bundle")] {
            let refused = ["providerType": "none", "sessionProviderPolicy": "localOnly",
                           "whisperModelProfile": profile, "whisperModelDirectory": directory]
            let data = try JSONSerialization.data(withJSONObject: refused)
            await assembly.applySettings(json: String(decoding: data, as: UTF8.self))
            #expect(try Data(contentsOf: assemblyConfiguration.fileURL) == savedBytes)
        }

        // Local-only mode forces Azure STT to false while keeping Whisper Local intact.
        let localPayload: [String: Any] = [
            "providerType": "none",
            "sessionProviderPolicy": "localOnly",
            "azureSpeechSttEnabled": true,
            "whisperModelProfile": WindowsWhisperModelProfile.base.rawValue,
            "whisperModelDirectory": "",
        ]
        let localData = try JSONSerialization.data(withJSONObject: localPayload)
        await assembly.applySettings(json: String(decoding: localData, as: UTF8.self))

        #expect(try assemblyConfiguration.load().windowsAzureSpeech?.stt == false)
        let state2 = settingsObject(await assembly.settingsStateJSON())
        #expect(state2["azureSpeechSttEnabled"] as? Bool == false)
        #expect(state2["sessionProviderPolicy"] as? String == "localOnly")
        #expect(state2["whisperModelProfile"] as? String == WindowsWhisperModelProfile.base.rawValue)
        #expect(state2["whisperModelDirectory"] as? String == "")
        #expect(state2["whisperModelDetected"] == nil)
    }

    @Test func rejectedFormDoesNotMutateWhisperPreferencesOrAcceptInvalidLocalSpeechEngine() async throws {
        let (assembly, store, _, dir) = try makeAssembly()
        defer { try? FileManager.default.removeItem(at: dir) }

        let defaults = UserDefaults.standard
        let previousProfile = WindowsWhisperLocalPreference.modelProfile()
        let previousDir = WindowsWhisperLocalPreference.modelDirectory()
        let previousEngine = defaults.object(forKey: WindowsLocalSpeechEngine.key)
        defer {
            WindowsWhisperLocalPreference.setModelProfile(previousProfile)
            WindowsWhisperLocalPreference.setModelDirectory(previousDir)
            if let previousEngine {
                defaults.set(previousEngine, forKey: WindowsLocalSpeechEngine.key)
            } else {
                defaults.removeObject(forKey: WindowsLocalSpeechEngine.key)
            }
        }

        WindowsWhisperLocalPreference.setModelProfile(.base)
        WindowsWhisperLocalPreference.setModelDirectory("orig-whisper-dir")
        defaults.set("whisper", forKey: WindowsLocalSpeechEngine.key)

        let baselineConfig = ProvidersConfiguration(sessionProviderPolicy: .localOnly)
        try store.save(baselineConfig)

        // 1. Invalid provider form must not mutate Whisper preferences.
        let invalidProviderPayload: [String: Any] = [
            "providerType": "invalid-provider",
            "sessionProviderPolicy": "configured",
            "whisperModelProfile": WindowsWhisperModelProfile.base.rawValue,
            "whisperModelDirectory": "",
        ]
        let invalidProviderData = try JSONSerialization.data(withJSONObject: invalidProviderPayload)
        await assembly.applySettings(json: String(decoding: invalidProviderData, as: UTF8.self))
        #expect(WindowsWhisperLocalPreference.modelProfile() == .base)
        #expect(WindowsWhisperLocalPreference.modelDirectory() == "orig-whisper-dir")
        #expect(try store.load() == baselineConfig)

        // 2. Non-string localSpeechEngine must be rejected without mutating saved state.
        let nonStringEnginePayload: [String: Any] = [
            "providerType": "none",
            "sessionProviderPolicy": "localOnly",
            "localSpeechEngine": 123,
            "whisperModelProfile": WindowsWhisperModelProfile.base.rawValue,
            "whisperModelDirectory": "",
        ]
        let nonStringEngineData = try JSONSerialization.data(withJSONObject: nonStringEnginePayload)
        await assembly.applySettings(json: String(decoding: nonStringEngineData, as: UTF8.self))
        #expect(WindowsLocalSpeechEngine.savedRaw == "whisper")
        #expect(WindowsWhisperLocalPreference.modelProfile() == .base)
        #expect(WindowsWhisperLocalPreference.modelDirectory() == "orig-whisper-dir")
        #expect(try store.load() == baselineConfig)

        // 3. Unavailable engine in localOnly (when static runtime is absent) must be rejected.
        if !WindowsLocalSpeechEngine.runtimeAvailable {
            let unavailablePayload: [String: Any] = [
                "providerType": "none",
                "sessionProviderPolicy": "localOnly",
                "localSpeechEngine": "parakeet-v3",
            ]
            let unavailableData = try JSONSerialization.data(withJSONObject: unavailablePayload)
            await assembly.applySettings(json: String(decoding: unavailableData, as: UTF8.self))
            #expect(WindowsLocalSpeechEngine.savedRaw == "whisper")
            #expect(try store.load() == baselineConfig)
        }

        // 4. localSpeechEngine under configured policy must be rejected.
        let configuredEnginePayload: [String: Any] = [
            "providerType": "none",
            "sessionProviderPolicy": "configured",
            "localSpeechEngine": "whisper",
        ]
        let configuredEngineData = try JSONSerialization.data(withJSONObject: configuredEnginePayload)
        await assembly.applySettings(json: String(decoding: configuredEngineData, as: UTF8.self))
        #expect(WindowsLocalSpeechEngine.savedRaw == "whisper")
        #expect(try store.load() == baselineConfig)
    }
}
