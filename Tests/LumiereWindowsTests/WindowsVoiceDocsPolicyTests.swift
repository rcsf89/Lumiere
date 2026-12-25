import Foundation
import Testing

// Static policy checks: documentation and the native settings UI must not
// advertise local Whisper dictation that the normal build does not include,
// and must state the real Azure precedence. Reads repository text only; it
// does not run the app or contact any provider.
@Suite("Voz: docs/UI honestos sobre Whisper local e precedência Azure")
struct WindowsVoiceDocsPolicyTests {
    private func repoText(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LumiereWindowsTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    @Test func docsDoNotAdvertiseUnavailableLocalWhisper() throws {
        let providers = try repoText("docs/lumiere/fornecedores-e-modelos.md")
        let guide = try repoText("docs/lumiere/voz-e-ditado.md")
        let readme = try repoText("README.md")
        for doc in [providers, guide, readme] {
            #expect(doc.contains("Local Whisper dictation: not available")
                || doc.contains("Local Whisper dictation is not available")
                || doc.contains("Local Whisper speech-to-text is not included"))
        }
        #expect(!providers.contains("user downloads just the `whisper.cpp` engine"))
        #expect(!providers.contains("Three profiles supported in Settings"))
        #expect(!guide.contains("offline local Whisper"))
    }

    @Test func docsStateAzurePrecedenceAndLocalOnlyConsequence() throws {
        let providers = try repoText("docs/lumiere/fornecedores-e-modelos.md")
        let guide = try repoText("docs/lumiere/voz-e-ditado.md")
        let offline = try repoText("docs/lumiere/voz-offline-pt-pt.md")
        let privacy = try repoText("PRIVACY.md")
        #expect(providers.contains("precedence"))
        #expect(guide.contains("precedence"))
        #expect(guide.contains("microphone dictation is unavailable in local-only mode"))
        #expect(offline.contains("dictation is unavailable in the normal build"))
        #expect(privacy.contains("does not by itself provide local dictation"))
        #expect(!(providers + guide).contains("official Azure region"))
    }

    @Test func settingsUiHidesUnsupportedWhisperControlsAndShowsPrecedence() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        #expect(ui.contains("ShowWindow(control, SW_HIDE)"))
        #expect(!ui.contains("whisperModelProfile\\\":"))
        #expect(ui.contains("Prioridade sobre a voz local PT-PT"))
        #expect(ui.contains("Prioridade sobre o ditado do fornecedor"))
    }

    @Test func settingsUiExplainsUnavailableEnginesAndEligibility() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        // Test the fallback for both an unknown stored engine and a known
        // engine whose runtime/model is unavailable, rather than a removed label.
        #expect(ui.contains(#"localEngine<0 ? L"Motor guardado indispon\u00edvel. Escolhe um motor ou escreve.""#))
        #expect(ui.contains(#"!localEngineAvailable ? L"Motor selecionado indispon\u00edvel. Podes escrever.""#))
        #expect(ui.contains("Whisper (modelo inclu"))
        #expect(ui.contains("(runtime eleg"))
        #expect(ui.contains("Runtime eleg"))
        #expect(ui.contains("modelo verificado ao ditar, ainda n"))
        #expect(ui.contains("Ditado local exige modo local; modelo verificado ao ditar."))
        #expect(!ui.contains("Outro motor selecionado."))
        #expect(!ui.contains("Sem ditado local nesta vers"))
    }
}
