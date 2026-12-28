import Foundation
import Testing
@testable import LumiereCore

@Suite("Subscription consent and credential-safe questions")
struct SubscriptionConsentAndCredentialTests {
    private let app = AppRef(bundleID: "example.test", name: "Teste", pid: 7)

    @Test(arguments: [
        "A palavra-passe é uma frase privada", "Palavra‑passe:\nfrase privada",
        "PIN = frase privada", "Password: frase privada", "Código de acesso: frase privada",
    ])
    func confirmationDoesNotEchoTheCredential(_ text: String) {
        let field = ScreenElement(id: ElementID(rawValue: "e1"), role: .textField, rawRole: "AXTextField", label: "Notas", app: app)
        let ctx = SafetyContext(target: TargetContext(app: app, element: field), now: Date())
        for lang in ["pt-PT", "en"] {
            let question = ConfirmationQuestion.text(for: .setValue(field.id, value: text), context: ctx, preferredLanguages: [lang])
            #expect(question.contains("••••"))
            #expect(!question.contains("privada"))
        }
        #expect(ConfirmationQuestion.cut(text, limit: 6) == "••••")
    }

    @Test func localizedPaidNoticeAndTermsRemainSeparate() throws {
        let title = "Subscribe · £4.99/month"
        let button = ScreenElement(id: ElementID(rawValue: "example"), role: .button, rawRole: "AXButton", label: title, app: app)
        let context = SafetyContext(target: TargetContext(app: app, element: button), now: Date())
        let action = Action.click(target: .element(button.id), button: .left, count: 1)
        let step = ActionStep(id: UUID(), action: action, origin: .fastPath)
        let before = SafetyGate().evaluate(step: step, context: context, taint: .clean, asksBefore: [], requestText: "Segue o canal")
        for lang in InterfaceLanguage.allCases {
            let shown = ConfirmationQuestion.interfaceText(for: action, context: context, language: lang)
            #expect(shown.hasPrefix(InterfaceText.localized("This subscription may incur a charge. ", language: lang)))
            #expect(shown.contains(title))
        }
        let after = SafetyGate().evaluate(step: step, context: context, taint: .clean, asksBefore: [], requestText: "Segue o canal")
        #expect(before == after)
        #expect(after.verdict == .confirm && !after.voiceConfirmationAllowed && !after.sessionRememberAllowed)
    }

    @Test func ordinaryTextSurvives() {
        #expect(ConfirmationQuestion.cut("Alterar a palavra-passe", limit: 30) == "Alterar a palavra-passe")
    }

    @Test(arguments: ["Seguir · 4,99 €/mês", "Subscrever com MB WAY", "Subscribe · £4.99/month", "Aderir — mensalidade"])
    func paidFollowDoesNotBecomeAFreeFollow(_ title: String) throws {
        let element = ScreenElement(id: ElementID(rawValue: "e1"), role: .button, rawRole: "AXButton", label: title, app: app)
        let ctx = SafetyContext(target: TargetContext(app: app, element: element), now: Date())
        for line in ["click @e1", "press space", "press return"] {
            let action = try #require(Action(line: line))
            let step = ActionStep(id: UUID(), action: action, origin: .fastPath)
            let result = SafetyGate().evaluate(step: step, context: ctx, taint: .clean, asksBefore: [], requestText: "Segue o canal")
            #expect(result.verdict == .confirm)
            #expect(result.reasons.contains(.payment))
            #expect(!result.sessionRememberAllowed && !result.voiceConfirmationAllowed)
        }
    }

    @Test func dialogPriceIsExplainedWithoutReadingItsTextAloud() throws {
        let element = ScreenElement(id: ElementID(rawValue: "e1"), role: .button, rawRole: "AXButton", label: "Subscrever", app: app)
        var target = TargetContext(app: app, element: element)
        target.dialogText = "9,99 € por mês; referência interna: exemplo"
        let action = try #require(Action(line: "click @e1"))
        #expect(SubscriptionChargeGuard.activatesPaidControl(action, target: target))
        let question = ConfirmationQuestion.text(for: action, context: SafetyContext(target: target, now: Date()), preferredLanguages: ["pt-PT"])
        #expect(question.hasPrefix("Esta subscrição pode ter custos."))
    }

    @Test(arguments: ["Seguir", "Follow PayPal", "Seguir · 4 999 seguidores", "Ver o preço de 4,99 €"])
    func unrelatedControlsAreNotReclassified(_ title: String) throws {
        let element = ScreenElement(id: ElementID(rawValue: "e1"), role: .button, rawRole: "AXButton", label: title, app: app)
        let action = try #require(Action(line: "click @e1"))
        #expect(!SubscriptionChargeGuard.activatesPaidControl(action, target: TargetContext(app: app, element: element)))
    }
}
