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
        let catalog = try repoText("Sources/CWinNative/lumiere_interface_catalog.h")
        #expect(ui.contains("ShowWindow(control, SW_HIDE)"))
        #expect(!ui.contains("whisperModelProfile\\\":"))
        #expect(ui.contains(#"uiText("ce2d54f3e547ce0c")"#))
        #expect(ui.contains(#"uiText("f8ca0c5439a334c9")"#))
        #expect(catalog.contains(#"{"ce2d54f3e547ce0c", {L"Prioridade sobre a voz local PT-PT.""#))
        #expect(catalog.contains(#"{"f8ca0c5439a334c9", {L"Prioridade sobre o ditado do fornecedor.""#))
    }

    @Test func settingsUiExplainsUnavailableEnginesAndEligibility() throws {
        let ui = try repoText("Sources/CWinNative/win_ui.cpp")
        let catalog = try repoText("Sources/CWinNative/lumiere_interface_catalog.h")
        // Test the fallback for both an unknown stored engine and a known
        // engine whose runtime/model is unavailable, rather than a removed label.
        #expect(ui.contains(#"localEngine<0 ? uiText("2a1451c143e29b40") :"#))
        #expect(ui.contains(#"!localEngineAvailable ? uiText("b8bb23f6fc1cb325") :"#))
        #expect(ui.contains(#"uiText("5da3c52b6f929036")"#))
        #expect(ui.contains(#"uiText("7c05fccb568c6f3f")"#))
        #expect(ui.contains(#"uiText("b972bd4a909d4db1")"#))
        #expect(ui.contains(#"uiText("6d20430a36b1a415")"#))
        #expect(ui.contains(#"uiText("a25ce54385fabf05")"#))
        #expect(catalog.contains(#"{"2a1451c143e29b40", {L"Motor guardado indispon\u00edvel. Escolhe um motor ou escreve.""#))
        #expect(catalog.contains(#"{"b8bb23f6fc1cb325", {L"Motor selecionado indispon\u00edvel. Podes escrever.""#))
        #expect(catalog.contains(#"{"5da3c52b6f929036", {L"Whisper (modelo inclu\u00eddo)""#))
        #expect(catalog.contains(#"{"7c05fccb568c6f3f", {L"Parakeet V3 (runtime eleg\u00edvel)""#))
        #expect(catalog.contains(#"{"6d20430a36b1a415", {L"Runtime eleg\u00edvel; modelo verificado ao ditar, ainda n\u00e3o pronto.""#))
        #expect(catalog.contains(#"{"a25ce54385fabf05", {L"Ditado local exige modo local; modelo verificado ao ditar.""#))
        #expect(!ui.contains("Outro motor selecionado."))
        #expect(!ui.contains("Sem ditado local nesta vers"))
    }
}
