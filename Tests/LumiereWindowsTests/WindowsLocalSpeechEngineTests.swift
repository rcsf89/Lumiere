import Foundation
import Testing
import LumiereCore
import LumiereProviders
@testable import LumiereWindows

@Suite("Reconhecimento local: seleção, consentimento e recusa")
struct WindowsLocalSpeechEngineTests {
    private struct Placeholder: OfflinePortugalDecoder {
        func prepare() async throws {}
        func transcribe(pcm16: Data) async throws -> String { "" }
    }
    @Test func defaultKeepsExistingWhisper() throws {
        let suite = "LocalSpeechSelection." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(WindowsLocalSpeechEngine.canSelect("whisper"))
        #expect(WindowsLocalSpeechEngine.decoder(whisper: Placeholder(), raw: "whisper", defaults: defaults) is Placeholder)
    }

    @Test func invalidLegacySelectionCannotUseBundledBaseOrLeakStoredValues() throws {
        let suite = "LocalSpeechSelection." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func canDecode() -> Bool {
            WindowsLocalSpeechEngine.decoder(whisper: Placeholder(), raw: WindowsLocalSpeechEngine.storedEngine(defaults: defaults), defaults: defaults) != nil
        }
        for invalid: Any in [42, "", "future", "https://example.invalid/private"] as [Any] {
            defaults.set(invalid, forKey: WindowsLocalSpeechEngine.key)
            #expect(WindowsLocalSpeechEngine.storedEngine(defaults: defaults) == "unavailable")
            #expect(!canDecode())
        }
        defaults.removeObject(forKey: WindowsLocalSpeechEngine.key)
        for key in [WindowsWhisperLocalPreference.modelProfileKey, WindowsWhisperLocalPreference.modelDirectoryKey] {
            for invalid: Any in [42, " ", "ggml-small-q5_1.bin", "ggml-large-v3-turbo-q5_0.bin", "example/elsewhere"] as [Any] {
                defaults.set(invalid, forKey: key)
                #expect(WindowsLocalSpeechEngine.displayedEngine(defaults: defaults) == "unavailable")
                #expect(!canDecode())
            }
            defaults.removeObject(forKey: key)
        }
        defaults.set("external", forKey: WindowsWhisperLocalPreference.modelDirectoryKey)
        WindowsLocalSpeechEngine.persistExplicitSelection("bogus", defaults: defaults)
        #expect(!canDecode())
        WindowsLocalSpeechEngine.persistExplicitSelection("whisper", defaults: defaults)
        #expect(WindowsLocalSpeechEngine.displayedEngine(defaults: defaults) == "whisper")
        #expect(defaults.object(forKey: WindowsWhisperLocalPreference.modelDirectoryKey) == nil)
        #expect(canDecode())
    }
    @Test func preflightReadsMetadataOnlyForAnExactCompiledWhisper() {
        var reads = 0
        func metadata(_ approved: Bool) -> Bool { reads += 1; return approved }
        func classify(_ raw: String, _ base: Bool, _ compiled: Bool, _ approved: Bool, _ sherpa: Bool) -> String {
            WindowsLocalSpeechPreflight.classify(raw: raw, baseSelected: base, whisperCompiled: compiled,
                                                manifestAndSizeEligible: metadata(approved), transducerCompiled: sherpa)
        }
        #expect(classify("unknown", true, true, true, true) == "unknown-engine")
        #expect(classify("whisper", false, true, true, true) == "unsupported-model-selection")
        #expect(classify("whisper", true, false, true, true) == "static-runtime-missing")
        #expect(classify("parakeet-v3", true, true, true, false) == "static-runtime-missing")
        #expect(classify("fluid-speech-pro", false, false, false, true) == "runtime-present-model-not-checked")
        #expect(reads == 0)
        #expect(classify("whisper", true, true, false, true) == "missing-or-unapproved-resources")
        #expect(classify("whisper", true, true, true, false) == "eligible-pending-weight-verification")
        #expect(reads == 2)
    }

    @Test func invalidChoiceDoesNotFallBackToExistingWhisper() {
        for id in ["", "other", "../../model", "file:///C:/test", "https://example.invalid", "FLUID-SPEECH-PRO"] {
            #expect(!WindowsLocalSpeechEngine.canSelect(id))
            #expect(WindowsLocalSpeechEngine.decoder(whisper: Placeholder(), raw: id) == nil)
        }
    }
    @Test func availabilityIsPerEngineWithoutFallback() {
        // Saved Parakeet + runtime must not label Whisper available.
        var r = WindowsLocalSpeechEngine.resolve(savedRaw: "parakeet-v3", whisperEligible: false, transducerRuntime: true)
        #expect(r.selected == .parakeet && r.parakeetAvailable && r.fluidAvailable && !r.whisperAvailable && r.selectedAvailable)
        // Saved Fluid without runtime must not hide an eligible Whisper.
        r = WindowsLocalSpeechEngine.resolve(savedRaw: "fluid-speech-pro", whisperEligible: true, transducerRuntime: false)
        #expect(r.selected == .fluid && r.whisperAvailable && !r.parakeetAvailable && !r.fluidAvailable && !r.selectedAvailable)
        // Unknown saved value selects nothing, even if Whisper is eligible.
        r = WindowsLocalSpeechEngine.resolve(savedRaw: "future-engine", whisperEligible: true, transducerRuntime: true)
        #expect(r.selected == nil && r.whisperAvailable && !r.selectedAvailable)
        // Absent preference keeps Whisper default; availability stays honest.
        r = WindowsLocalSpeechEngine.resolve(savedRaw: nil, whisperEligible: false, transducerRuntime: true)
        #expect(r.selected == .whisper && !r.selectedAvailable && r.parakeetAvailable)
    }
    @Test func unavailableEngineReasonsKeepTheExactSelection() {
        func reason(_ raw: String, base: Bool = true, whisper: Bool = true, transducer: Bool = false) -> VoiceInputFailureReason {
            WindowsLocalSpeechEngine.unavailableReason(raw: raw, baseSelected: base,
                whisperCompiled: whisper, transducerCompiled: transducer)
        }
        #expect(reason("unknown") == .selectionInvalid)
        #expect(reason("whisper", base: false) == .selectionInvalid)
        #expect(reason("whisper", whisper: false) == .engineMissing)
        #expect(reason("whisper") == .modelUnavailable)
        #expect(reason("parakeet-v3") == .engineMissing)
        #expect(reason("fluid-speech-pro", transducer: true) == .modelUnavailable)
    }

    @Test func regionalDualDefaultRequiresEligibleEditionAndNoPriorChoice() {
        func resolve(_ raw: String?, _ dual: Bool, legacy: Bool = false) -> WindowsLocalSpeechEngine.Resolution {
            WindowsLocalSpeechEngine.resolve(savedRaw: raw, whisperEligible: false,
                transducerRuntime: false, dualAvailable: dual, hasLegacyWhisperChoice: legacy)
        }
        #expect(resolve(nil, true).selected == .regionalDual)
        #expect(resolve(nil, true).selectedAvailable)
        #expect(resolve(nil, false).selected == .whisper)
        #expect(resolve(nil, true, legacy: true).selected == .whisper)
        #expect(resolve("whisper", true).selected == .whisper)
        #expect(resolve("parakeet-v3", true).selected == .parakeet)
        #expect(resolve("fluid-speech-pro", true).selected == .fluid)
        #expect(resolve("unknown", true).selected == nil)
        #expect(resolve("regional-dual", false).selected == .regionalDual)
        #expect(!resolve("regional-dual", false).selectedAvailable)
        #expect(WindowsLocalSpeechEngine.unavailableReason(raw: "regional-dual", baseSelected: true,
            whisperCompiled: true, transducerCompiled: true) == .modelUnavailable)
        let absent = WindowsLocalSpeechPreflight.classify(raw: "regional-dual", baseSelected: true,
            whisperCompiled: true, manifestAndSizeEligible: true, transducerCompiled: true, dualAvailable: false)
        let eligible = WindowsLocalSpeechPreflight.classify(raw: "regional-dual", baseSelected: false,
            whisperCompiled: false, manifestAndSizeEligible: false, transducerCompiled: false, dualAvailable: true)
        #expect(absent == "missing-or-unapproved-resources")
        #expect(eligible == "eligible-pending-weight-verification")
    }

    @Test func regionalDualUsesOnlyPreparedExactLocalesAndRefusesMissingModels() async throws {
        struct MarkerSession: WindowsRegionalDualSession {
            let locale: LocalSpeechLocale
            func transcribe(pcm16: Data) throws -> String { locale.rawValue }
        }
        let decoder = WindowsRegionalDualDecoder(openSession: { MarkerSession(locale: $0) })
        let provider = OfflinePortugalSpeechProvider(decoder: decoder)
        let format = OfflinePortugalSpeechProvider.format
        #expect(await provider.supportedLocales() == LocalSpeechLocale.allCases.map { $0.rawValue })
        await #expect(throws: VoiceInputFailureReason.languageUnsupported.error) { try await decoder.prepare() }
        for language in LocalSpeechLocale.allCases {
            let session = try await provider.makeSession(locale: language.rawValue, format: format)
            let pcm = Data([1, 0, 2, 0])
            try await session.append(AudioChunk(format: format, data: pcm, hostTimeNanos: 0))
            try await session.finishInput()
            var results = session.transcripts.makeAsyncIterator()
            let final = try await results.next()
            #expect(final?.text == language.rawValue && final?.locale == language.rawValue && final?.isFinal == true)
            await session.cancel()
            let other: LocalSpeechLocale = language == .portugal ? .japanese : .portugal
            await #expect(throws: VoiceInputFailureReason.modelPreparationFailed.error) {
                _ = try await decoder.transcribe(pcm16: pcm, language: other)
            }
        }
        await #expect(throws: VoiceInputFailureReason.languageUnsupported.error) {
            _ = try await provider.makeSession(locale: "pt-BR", format: format)
        }

        let missing = WindowsRegionalDualDecoder(openSession: { locale in
            guard locale != .japanese else { throw VoiceInputFailureReason.modelUnavailable.error }
            return MarkerSession(locale: locale)
        })
        try await missing.prepare(language: .english)
        await #expect(throws: VoiceInputFailureReason.modelUnavailable.error) {
            try await missing.prepare(language: .japanese)
        }
        await #expect(throws: VoiceInputFailureReason.modelPreparationFailed.error) {
            _ = try await missing.transcribe(pcm16: Data([1, 0]), language: .english)
        }
        await #expect(throws: VoiceInputFailureReason.modelPreparationFailed.error) {
            _ = try await missing.transcribe(pcm16: Data([1, 0]), language: .japanese)
        }
    }

    @Test func reviewedBuildRequiredForTransducers() {
        for id in ["parakeet-v3", "fluid-speech-pro"] {
            let engine = WindowsLocalSpeechEngine.decoder(whisper: Placeholder(), raw: id)
            #expect(!(engine is Placeholder))
            #expect((engine != nil) == WindowsLocalSpeechEngine.runtimeAvailable)
            #expect(WindowsLocalSpeechEngine.canSelect(id) == WindowsLocalSpeechEngine.runtimeAvailable)
        }
    }
}
