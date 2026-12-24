import Foundation
import Testing
import VersaillesProviders
@testable import VersaillesWindows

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
    @Test func reviewedBuildRequiredForTransducers() {
        for id in ["parakeet-v3", "fluid-speech-pro"] {
            let engine = WindowsLocalSpeechEngine.decoder(whisper: Placeholder(), raw: id)
            #expect(!(engine is Placeholder))
            #expect((engine != nil) == WindowsLocalSpeechEngine.runtimeAvailable)
            #expect(WindowsLocalSpeechEngine.canSelect(id) == WindowsLocalSpeechEngine.runtimeAvailable)
        }
    }
}
