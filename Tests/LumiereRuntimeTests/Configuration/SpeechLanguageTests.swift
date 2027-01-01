import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime

@Suite("Language of the app and of the speech")
struct SpeechLanguageTests {
    private func storeFixture(_ value: String, key: String, in defaults: UserDefaults) throws {
        defaults.set(value, forKey: key)
        #if os(Linux)
        // swift-corelibs/Foundation in the portable test runner can return nil
        // immediately after a named-domain set when unrelated suites are being
        // created concurrently. Materialise ONLY this synthetic test fixture
        // before asking the real language selector to read it. Assert the
        // synchronisation succeeds and preserve the original exact-value checks.
        try #require(defaults.synchronize(), "The isolated Linux fixture domain did not materialise")
        #endif
    }

    @Test func sentencesArePortugueseOnlyWhenItIsTheFirstLanguage() {
        func text(_ languages: [String]) -> String { appText("Ajustes", "Settings", preferredLanguages: languages) }
        #expect(text(["pt-BR"]) == "Ajustes")
        #expect(text(["pt-PT", "en-US"]) == "Ajustes")
        #expect(text(["en-US", "pt-BR"]) == "Settings")
        #expect(text(["de-DE"]) == "Settings")
        #expect(text([]) == "Settings")
        #expect(OnboardingLocale.system(preferredLanguages: ["pt-BR"]) == .ptBR)
        #expect(OnboardingLocale.system(preferredLanguages: ["fr-FR", "pt-BR"]) == .en)
    }

    @Test(arguments: [
        (["pt-BR"], "US", "pt-BR"),
        (["en-US", "pt-PT"], "US", "pt-PT"),
        (["pt_BR", "pt-PT"], "PT", "pt-BR"),
        (["pt-Latn-PT"], "BR", "pt-PT"),
        (["pt"], "PT", "pt-PT"),
        (["en-US"], "BR", "pt-BR"),
        (["en-GB"], "PT", "pt-PT"),
        (["en-US"], "US", "en-US"),
        (["de-DE"], nil, "en-US"),
        ([], nil, "en-US"),
    ] as [([String], String?, String)])
    func automaticSpeechFollowsAnyLanguageOrTheRegion(languages: [String], region: String?, expected: String) {
        #expect(SpeechLanguage.automatic.locale(preferredLanguages: languages, region: region) == expected)
        #expect(SpeechLanguage.portuguesePortugal.locale(preferredLanguages: languages, region: region) == "pt-PT")
        #expect(SpeechLanguage.portuguese.locale(preferredLanguages: languages, region: region) == "pt-BR")
        #expect(SpeechLanguage.english.locale(preferredLanguages: languages, region: region) == "en-US")
        #expect(WakeSettings.recognizerLocale(language: .automatic, preferredLanguages: languages, region: region) == expected)
    }

    @Test func theChoiceIsKept() throws {
        let name = "SpeechLanguageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(SpeechLanguage.defaultsKey == "Lumiere.speechLanguage")
        try storeFixture("portuguese", key: "OtherApp.speechLanguage", in: defaults)
        #expect(defaults.string(forKey: SpeechLanguage.defaultsKey) == nil)
        #if os(Windows)
        #expect(SpeechLanguage.current(in: defaults) == .portuguesePortugal)
        #expect(SpeechLanguage.currentLocale(in: defaults) == "pt-PT")
        #else
        #expect(SpeechLanguage.current(in: defaults) == .automatic)
        #endif
        try storeFixture(SpeechLanguage.portuguesePortugal.rawValue, key: SpeechLanguage.defaultsKey, in: defaults)
        #expect(SpeechLanguage.currentLocale(in: defaults) == "pt-PT")
        try storeFixture("portuguese", key: SpeechLanguage.defaultsKey, in: defaults)
        #expect(SpeechLanguage.currentLocale(in: defaults) == "pt-BR")
        try storeFixture(SpeechLanguage.english.rawValue, key: SpeechLanguage.defaultsKey, in: defaults)
        #expect(SpeechLanguage.current(in: defaults) == .english)
        #expect(SpeechLanguage.currentLocale(in: defaults) == "en-US")
        try storeFixture("automatic", key: SpeechLanguage.defaultsKey, in: defaults)
        #expect(SpeechLanguage.current(in: defaults) == .automatic)
        try storeFixture("klingon", key: SpeechLanguage.defaultsKey, in: defaults)
        #expect(SpeechLanguage.current(in: defaults) == .automatic)
    }

    @Test(arguments: [
        ("portuguesePortugal", "pt-PT"), ("pt-PT", "pt-PT"),
        ("pt_PT", "pt-PT"), ("PT-pt", "pt-PT"), ("pt-Latn-PT", "pt-PT"),
        ("portuguese", "pt-BR"), ("pt-BR", "pt-BR"), ("pt_BR", "pt-BR"),
        ("PT-br", "pt-BR"), ("pt-Latn-BR", "pt-BR"),
    ])
    func explicitRegionalPreferencesNeverFollowSystemRegion(_ stored: String, _ expected: String) throws {
        let suite = "SpeechLanguageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try storeFixture(stored, key: SpeechLanguage.defaultsKey, in: defaults)
        let language = SpeechLanguage.current(in: defaults)
        #expect(language != .automatic)
        #expect(language.locale(preferredLanguages: ["pt-BR"], region: "BR") == expected)
        #expect(language.locale(preferredLanguages: ["pt-PT"], region: "PT") == expected)
        #expect(language.locale(preferredLanguages: ["en-US"], region: "US") == expected)
        #expect(SpeechLanguage.currentLocale(in: defaults) == expected)
        #expect(defaults.string(forKey: SpeechLanguage.defaultsKey) == stored)
    }

    @Test func theSelectorReadsInBothLanguages() {
        #expect(SpeechLanguage.settingTitle(preferredLanguages: ["pt-BR"]) == "Idioma da fala")
        #expect(SpeechLanguage.settingTitle(preferredLanguages: ["en-US"]) == "Speech language")
        #if os(Windows)
        let additional = ["Español", "Français", "Deutsch", "日本語", "简体中文"]
        #expect(SpeechLanguage.allCases.suffix(5).map { $0.locale() } == ["es-ES", "fr-FR", "de-DE", "ja-JP", "zh-CN"])
        #else
        let additional: [String] = []
        #endif
        #expect(SpeechLanguage.allCases.map { $0.title(preferredLanguages: ["pt-BR"]) } == ["Automático", "Português (Portugal)", "Português (Brasil)", "English"] + additional)
        #expect(SpeechLanguage.allCases.map { $0.title(preferredLanguages: ["en-US"]) } == ["Automatic", "Português (Portugal)", "Português (Brasil)", "English"] + additional)
    }

    @Test func europeanPortugueseMessagesPreserveTheOtherVariants() {
        #expect(SpokenMessages.writing(preferredLanguages: ["pt-PT"]) == "A escrever")
        #expect(SpokenMessages.writing(preferredLanguages: ["pt-BR"]) == "Escrevendo")
        #expect(SpokenMessages.writing(preferredLanguages: ["en-US"]) == "Writing")
        #expect(SpokenMessages.alreadyPlaying(preferredLanguages: ["pt-PT"]) == "Já está a reproduzir")
        #expect(SpokenMessages.tabNotConfirmed(preferredLanguages: ["pt-PT"]).contains("separador"))
        #expect(SpokenMessages.tabNotConfirmed(preferredLanguages: ["pt-BR"]).contains("aba"))
        #expect(SpokenMessages.tabNotConfirmed(preferredLanguages: ["en-US"]).contains("tab"))
        #expect(SpokenMessages.withheldData([.password], preferredLanguages: ["pt-PT"])?.contains("palavra-passe") == true)
    }

    @Test func regionalFallbacksAreExplicitAndDoNotRewriteUserText() {
        #expect(SpokenMessages.notFoundOnTheScreen(preferredLanguages: ["pt-PT"]) == "Não encontrei isso no ecrã.")
        #expect(SpokenMessages.notFoundOnTheScreen(preferredLanguages: ["pt-BR"]) == "Não achei isso na tela.")
        #expect(SpokenMessages.needsTextModel(preferredLanguages: ["pt-PT"]).contains("Definições"))
        #expect(SpokenMessages.textModelFailure(LumiereError.http(status: 401, bodyPreview: "secret"),
                                                preferredLanguages: ["pt-PT"])?.contains("Confirma-a") == true)
        #expect(SpokenMessages.textModelFailure(LumiereError.http(status: 401, bodyPreview: "secret"),
                                                preferredLanguages: ["pt-PT"])?.contains("secret") == false)
    }

    /// Setup saved in one language opens in the language of the system.
    @Test func everySetupTextExistsInBothLanguages() {
        for step in OnboardingStep.allCases {
            #expect(OnboardingStrings.stepTitle(step, locale: .en) != OnboardingStrings.stepTitle(step, locale: .ptBR))
            #expect(OnboardingStrings.stepBody(step, locale: .en) != OnboardingStrings.stepBody(step, locale: .ptBR))
            #expect(OnboardingStrings.primaryActionLabel(step, locale: .en) != OnboardingStrings.primaryActionLabel(step, locale: .ptBR))
            #expect((OnboardingStrings.skipActionLabel(step, locale: .en) == nil) == (OnboardingStrings.skipActionLabel(step, locale: .ptBR) == nil))
        }
        #expect(OnboardingStrings.permissionTitle(.screenRecording, locale: .en) == "Screen & System Audio Recording")
    }

    /// The code in the log does not depend on the language the refusal was said in.
    @Test(arguments: [
        (SafetyReason.controlCharacter, "controlCharacter"), (.selfApproval, "selfApproval"), (.permissionDialog, "permissionDialog"),
        (.paymentOrIdentityData, "paymentOrIdentityData"), (.suspiciousScreenText, "suspiciousScreenText"),
        (.secureField, "secureField"), (.dangerousURLScheme, "dangerousURL"), (.catastrophicDestruction, "destructive"),
        (.unknownTarget, "unknownTarget"),
    ])
    func aRefusalHasTheSameCodeInBothLanguages(reason: SafetyReason, code: String) {
        let evaluation = SafetyEvaluation(
            verdict: .block, risk: .high, reasons: [reason], summary: "",
            requiresPhysicalConfirmation: false, voiceConfirmationAllowed: false, sessionRememberAllowed: false)
        let step = ActionStep(id: UUID(), action: .typeText(text: "oi", into: nil), origin: .planner)
        let portuguese = SafetyBlockMessage.message(for: evaluation, step: step, preferredLanguages: ["pt-BR"])
        let english = SafetyBlockMessage.message(for: evaluation, step: step, preferredLanguages: ["en-US"])
        let portugal = SafetyBlockMessage.message(for: evaluation, step: step, preferredLanguages: ["pt-PT"])
        #expect(portuguese != english)
        #expect(LoopDiagnostics.blockCode(forMessage: portuguese) == code)
        #expect(LoopDiagnostics.blockCode(forMessage: english) == code)
        #expect(LoopDiagnostics.blockCode(forMessage: portugal) == code)
        #expect(portugal != english)
    }
}
