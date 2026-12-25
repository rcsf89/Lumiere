import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
@testable import VersaillesWindows

private actor SettingsTestSecretStore: SecretStore {
    private var storage: [SecretRef: Secret] = [:]

    func secret(for ref: SecretRef) async throws -> Secret? {
        storage[ref]
    }

    func setSecret(_ secret: Secret, for ref: SecretRef) async throws {
        storage[ref] = secret
    }

    func removeSecret(for ref: SecretRef) async throws {
        storage.removeValue(forKey: ref)
    }
}

@Suite("Windows Azure STT and Whisper Local settings")
struct WindowsSpeechAndWhisperSettingsTests {
    private func makeAssembly() throws -> (WindowsSessionAssembly, ConfigurationStore, SettingsTestSecretStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("versailles-win-speech-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ConfigurationStore(fileURL: dir.appendingPathComponent("providers.json"))
        let secrets = SettingsTestSecretStore()
        let assembly = WindowsSessionAssembly(secrets: secrets, configurationStore: store)
        return (assembly, store, secrets, dir)
    }

    private func settingsObject(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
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

        let whisperDir = dir.appendingPathComponent("whisper-models", isDirectory: true)
        try FileManager.default.createDirectory(at: whisperDir, withIntermediateDirectories: true)
        try Data([0x42]).write(to: whisperDir.appendingPathComponent(WindowsWhisperModelProfile.smallQ5.rawValue))

        // Configured mode: Azure STT + Whisper Local round-trip.
        let configuredPayload: [String: Any] = [
            "providerType": "none",
            "sessionProviderPolicy": "configured",
            "azureSpeechEnabled": false,
            "azureSpeechSttEnabled": true,
            "azureSpeechRegion": "francecentral",
            "azureSpeechKey": "test-f0-key-value",
            "azureSpeechVoice": AzureNeuralVoice.ptPTRaquel.rawValue,
            "whisperModelProfile": WindowsWhisperModelProfile.smallQ5.rawValue,
            "whisperModelDirectory": whisperDir.path,
        ]
        let configuredData = try JSONSerialization.data(withJSONObject: configuredPayload)
        await assembly.applySettings(json: String(decoding: configuredData, as: UTF8.self))

        let state1 = settingsObject(await assembly.settingsStateJSON())
        #expect(state1["azureSpeechSttEnabled"] as? Bool == true)
        #expect(state1["whisperModelProfile"] as? String == WindowsWhisperModelProfile.smallQ5.rawValue)
        #expect(state1["whisperModelDirectory"] as? String == whisperDir.path)
        #expect(state1["whisperModelDetected"] == nil)

        // Local-only mode forces Azure STT to false while keeping Whisper Local intact.
        let localPayload: [String: Any] = [
            "providerType": "none",
            "sessionProviderPolicy": "localOnly",
            "azureSpeechSttEnabled": true,
            "whisperModelProfile": WindowsWhisperModelProfile.largeV3TurboQ5.rawValue,
            "whisperModelDirectory": whisperDir.path,
        ]
        let localData = try JSONSerialization.data(withJSONObject: localPayload)
        await assembly.applySettings(json: String(decoding: localData, as: UTF8.self))

        #expect(try assemblyConfiguration.load().windowsAzureSpeech?.stt == false)
        let state2 = settingsObject(await assembly.settingsStateJSON())
        #expect(state2["azureSpeechSttEnabled"] as? Bool == false)
        #expect(state2["whisperModelProfile"] as? String == WindowsWhisperModelProfile.largeV3TurboQ5.rawValue)
        #expect(state2["whisperModelDirectory"] as? String == whisperDir.path)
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
            "whisperModelProfile": WindowsWhisperModelProfile.largeV3TurboQ5.rawValue,
            "whisperModelDirectory": "should-not-persist",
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
            "whisperModelProfile": WindowsWhisperModelProfile.smallQ5.rawValue,
            "whisperModelDirectory": "should-not-persist-engine",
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
