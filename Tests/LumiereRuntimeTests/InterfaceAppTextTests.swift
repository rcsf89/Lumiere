import Testing
import LumiereCore
@testable import LumiereRuntime

@Suite("An explicit display occurrence does not change legacy speech-language routing")
struct InterfaceAppTextTests {
    @Test func explicitSpeechLanguagesKeepTheirOldMeaning() {
        #expect(appText("voz pt", "en voice", preferredLanguages: ["pt-BR"]) == "voz pt")
        #expect(appText("voz pt", "en voice", preferredLanguages: ["en-US", "pt-PT"]) == "en voice")
        #expect(appText("voz pt", "en voice", preferredLanguages: []) == "en voice")
    }

    #if os(Windows)
    @Test func windowsPresentationUsesItsOwnLocale() {
        #expect(interfaceAppText("Guardar", "Save", language: .german) == "Speichern")
        let marker = #"\(app.displayName)"#
        #expect(interfaceAppText(#"Abrindo \(app.displayName)"#, #"Opening \(app.displayName)"#,
                                 arguments: [marker: "QA"], language: .german) == "QA wird geöffnet")
    }
    #endif
}
