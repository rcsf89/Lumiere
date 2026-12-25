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
    @Test func defaultKeepsExistingWhisper() {
        #expect(WindowsLocalSpeechEngine.canSelect("whisper"))
        #expect(WindowsLocalSpeechEngine.decoder(whisper: Placeholder(), raw: "whisper") is Placeholder)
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
