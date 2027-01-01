import Testing
import LumiereCore
@testable import LumiereRuntime

@Suite("R11 truthful typed notices preserve independent display and speech languages")
struct RuntimeInterfaceNoticeTests {
    @Test func unsupportedContinuousScrollHasExactSevenLanguageWording() {
        let notice = RuntimeInterfaceNotice.continuousScrollUnsupported
        let expected: [InterfaceLanguage: String] = [
            .portuguese: "Não é possível verificar a deslocação contínua neste alvo. Parei sem repetir a ação.",
            .english: "Continuous scrolling cannot be verified for this target. I stopped without repeating the action.",
            .spanish: "No se puede verificar el desplazamiento continuo en este objetivo. Me he detenido sin repetir la acción.",
            .french: "Le défilement continu ne peut pas être vérifié sur cette cible. Je me suis arrêté sans répéter l’action.",
            .german: "Kontinuierliches Scrollen lässt sich für dieses Ziel nicht verifizieren. Ich habe angehalten, ohne den Vorgang zu wiederholen.",
            .japanese: "この対象で連続スクロールを確認できません。操作を繰り返さずに停止しました。",
            .chinese: "无法验证此目标的连续滚动操作。我已停止，没有重复操作。"
        ]
        #expect(expected.count == InterfaceLanguage.allCases.count)
        for language in InterfaceLanguage.allCases {
            #expect(notice.text(for: language) == expected[language])
        }
        // Unlike the historical targetChanged() status, this neither asserts
        // that the window moved nor claims a mouse click or invites another attempt.
    }

    @Test(arguments: RuntimeInterfaceNotice.allCases)
    func configuredSpeechLocaleIsIndependentOfTheSevenDisplayLanguages(notice: RuntimeInterfaceNotice) {
        let pt = notice.text(for: .portuguese)
        let en = notice.text(for: .english)
        for interface in InterfaceLanguage.allCases {
            let ui = notice.text(for: interface)
            #expect(!ui.isEmpty)
            #expect(notice.speechText(preferredLanguages: ["pt-PT"]) == pt)
            // Legacy bilingual status wording remains Portuguese for either
            // supported variant; the speech pipeline still owns pronunciation.
            #expect(notice.speechText(preferredLanguages: ["pt-BR"]) == pt)
            #expect(notice.speechText(preferredLanguages: ["en-US"]) == en)
            #expect(notice.speechText(preferredLanguages: ["en-US", "pt-PT"]) == en)
            #expect(notice.speechText(preferredLanguages: []) == en)
            #expect(notice.text(for: interface) == ui)
        }
        #expect(Set(InterfaceLanguage.allCases.map { notice.text(for: $0) }).count == InterfaceLanguage.allCases.count)
    }

    @Test func wholeValueJapaneseRetainsExactMatchWithoutClaimingMutation() {
        #expect(RuntimeInterfaceNotice.wholeValueAlreadySatisfied.text(for: .japanese) ==
                "入力欄には指定されたテキストと完全に一致する内容がすでに入っていました。変更せずに停止しました。")
    }
}
