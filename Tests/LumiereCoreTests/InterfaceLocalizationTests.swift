import Foundation
import Testing
@testable import LumiereCore

@Suite("An explicit interface language is not a voice or model setting")
struct InterfaceLocalizationTests {
    @Test func sevenIndependentPreferenceValues() throws {
        let suite = "org.lumiere.qa.ui-language." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("pt-BR", forKey: "speechLanguage")
        let labels: [InterfaceLanguage: String] = [.portuguese: "Guardar", .english: "Save",
            .spanish: "Guardar", .french: "Enregistrer", .german: "Speichern", .japanese: "保存", .chinese: "保存"]
        #expect(InterfaceLanguage.allCases.map(\.rawValue) == ["pt-PT", "en", "es-ES", "fr-FR", "de-DE", "ja-JP", "zh-CN"])
        #if os(Windows)
        #expect(InterfaceLanguage.current(in: defaults) == .portuguese)
        #endif
        for language in InterfaceLanguage.allCases {
            InterfaceLanguage.save(language, in: defaults)
            #expect(InterfaceLanguage.current(in: defaults) == language)
            #expect(InterfaceText.localized("Guardar", language: .current(in: defaults)) == labels[language])
            #expect(InterfaceText.localized(id: "13e51a210f45ed1b", fallback: "Guardar", language: language) == labels[language])
            #expect(defaults.string(forKey: "speechLanguage") == "pt-BR")
            #expect(!language.nativeName.isEmpty)
        }
        defaults.set("fr-FR/../../model", forKey: InterfaceLanguage.defaultsKey)
        #if os(Windows)
        #expect(InterfaceLanguage.current(in: defaults) == .portuguese)
        #endif
    }

    @Test func unknownAndExcludedKeysPreserveOriginals() {
        #expect(InterfaceText.localized("QAZ testing label", language: .japanese) == "QAZ testing label")
        #expect(InterfaceText.localized("rótulo-sintético", english: "synthetic-label", language: .english) == "synthetic-label")
        #expect(InterfaceText.localized(id: "13e51a210f45ed1b", fallback: "Stale source", language: .german) == "Stale source")
        #expect(InterfaceText.localized(id: "49378d5d56018ca1", fallback: "Lumiere's own window", language: .french) == "Lumiere's own window")
        #expect(InterfaceText.localized("damage the computer", language: .japanese) == "damage the computer")
    }

    @Test func structuredArgumentsAreInertAndMayMove() {
        let opening = #"Opening \(app.displayName)"#
        let key = #"\(app.displayName)"#
        let payload = #"\(app.displayName) «✓»"#
        #expect(InterfaceText.formatted(opening, arguments: [key: payload], language: .german) == payload + " wird geöffnet")
        #expect(InterfaceText.formatted(opening, arguments: [key: payload], language: .english) == "Opening " + payload)
        #expect(InterfaceText.formatted(opening, arguments: [:], language: .german) == "…")
        #expect(InterfaceText.localized(opening, language: .english) == "…")
        #expect(InterfaceText.filling(#"\(b) \(a) \(b)"#, arguments: [#"\(a)"#: #"\(b)"#, #"\(b)"#: "B"]) == #"B \(b) B"#)
        #expect(InterfaceText.filling("literal", arguments: [key: "x"]) == "…")
    }
}
