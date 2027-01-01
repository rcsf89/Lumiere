import Testing
import LumiereCore
@testable import LumiereWindows

@Suite("R12 acknowledged Settings caption payload")
struct WindowsSettingsCaptionTests {
    private func cells(_ caption: WindowsSettingsCaption) -> [String] {
        let bytes = caption.bytes
        guard bytes.last == 0 else { return [] }
        return bytes.dropLast().split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    @Test(arguments: InterfaceLanguage.allCases)
    func fixedTrustedStatusCarriesAllSevenCells(language: InterfaceLanguage) {
        let source = "Definições guardadas."
        let message = WindowsSettingsCaption.reviewed(source: source, language: language)
        #expect(message.fallback == InterfaceText.localized(source, language: language))
        #expect(cells(message) == InterfaceLanguage.allCases.map { InterfaceText.localized(source, language: $0) })
        #expect(Set(cells(message)).count == 7)
        #expect(InterfaceLanguage.allCases.map(\.rawValue) == ["pt-PT","en","es-ES","fr-FR","de-DE","ja-JP","zh-CN"])
    }

    @Test func opaqueCallerNeverGetsAKeyEvenForAnExactTranslation() {
        let opaque = WindowsSettingsCaption.opaque("Definições guardadas.")
        #expect(opaque.bytes.isEmpty)
        #expect(opaque.fallback == "Definições guardadas.")
        let missing = WindowsSettingsCaption.reviewed(source: "R12 private fixture", language: .german)
        #expect(missing.bytes.isEmpty && missing.fallback == "R12 private fixture")
        #expect(InterfaceText.fixedDisplayVariants(forReviewedSource:"R12 unknown \\(value)") == nil)
    }

    @Test func badBoundedValuesNeverReplaceFallback() {
        for bad in ["","with\u{0}NUL","\u{85}","\u{202e}unsafe","line\nbreak",String(repeating:"界",count:683)] {
            let caption = WindowsSettingsCaption.fixed(language: .english) { $0 == .french ? bad : $0.rawValue }
            #expect(caption.fallback == "en" && caption.bytes.isEmpty)
        }
        let edge=WindowsSettingsCaption.fixed(language: .english) { _ in String(repeating:"a",count:2048) }
        #expect(edge.bytes.count == 7 * 2049)
    }
}

@Test func canonicalFullSavePaintIDsAreNotAnAuthorityOrFormParser() {
    let invalid:[Any?]=[nil,17,true,"","0","00","01","+1","-1","1.0","1e4"," 1","1 ","１","٧","18446744073709551616","1\0","123456789012345678901"]
    for input in invalid { #expect(WindowsSettingsSavePresentation.id(input)==nil) }
    for value:UInt64 in [1,9,10,UInt64.max] { #expect(WindowsSettingsSavePresentation.id(String(value))==value) }
}

@Test func overlappingSaveNoticeHasSevenDistinctNonemptyCells() {
    let text=WindowsSettingsSavePresentation.busy(in: .portuguese)
    let locales=InterfaceLanguage.allCases
    let variants=text.bytes.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    #expect(variants.count==7 && Set(variants).count==7)
    for (i,l) in locales.enumerated() {
        #expect(WindowsSettingsSavePresentation.busy(in: l).fallback==variants[i])
    }
    #expect(variants.first=="Ainda estou a guardar as alterações anteriores. Não iniciei uma nova gravação.")
    #expect(variants[1]=="The previous changes are still being saved. I did not start another save.")
}
