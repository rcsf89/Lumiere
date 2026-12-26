import Foundation
import Testing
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
    @Test func reviewedBuildRequiredForTransducers() {
        for id in ["parakeet-v3", "fluid-speech-pro"] {
            let engine = WindowsLocalSpeechEngine.decoder(whisper: Placeholder(), raw: id)
            #expect(!(engine is Placeholder))
            #expect((engine != nil) == WindowsLocalSpeechEngine.runtimeAvailable)
            #expect(WindowsLocalSpeechEngine.canSelect(id) == WindowsLocalSpeechEngine.runtimeAvailable)
        }
    }
}
