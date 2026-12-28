import Foundation
import Testing
@testable import LumiereCore

/// M10 (field test, 21/12/2026): confirmations said the raw action or a cut window title, never the item or the value.
@Suite("Confirmation question in plain words")
struct ConfirmationQuestionTests {
    private static let notes = AppRef(bundleID: "com.apple.Notes", name: "Notas", pid: 274)
    private static let browser = AppRef(bundleID: "com.example.ardia", name: "Ardia", pid: 900)
    private static let calculator = AppRef(bundleID: "com.apple.calculator", name: "Calculadora", pid: 77)

    private func context(
        _ app: AppRef,
        element: ScreenElement?,
        url: URL? = nil,
        windowTitle: String? = nil,
        secure: Bool = false
    ) -> SafetyContext {
        SafetyContext(
            target: TargetContext(
                app: app,
                windowTitle: windowTitle,
                url: url,
                element: element,
                isSecureTextField: secure
            ),
            now: Date(timeIntervalSince1970: 1)
        )
    }

    private func element(_ role: ElementRole, label: String?, app: AppRef) -> ScreenElement {
        ScreenElement(id: ElementID(rawValue: "e9"), role: role, rawRole: "AX", label: label, app: app)
    }

    private static func portuguese(for action: Action, context: SafetyContext) -> String {
        ConfirmationQuestion.text(for: action, context: context, preferredLanguages: ["pt-BR"])
    }

    private var noteRow: ScreenElement { element(.row, label: "Teste Lumiere", app: Self.notes) }

    @Test func interfaceCopyInSevenLanguagesLeavesLegacyApprovalTextAlone() {
        let c = context(Self.browser, element: nil)
        let expected: [InterfaceLanguage: String] = [
            .portuguese: "Esperar?", .english: "Wait?", .spanish: "¿Esperar?", .french: "Attendre ?",
            .german: "Warten?", .japanese: "待機しますか？", .chinese: "要等待吗？",
        ]
        for lang in InterfaceLanguage.allCases {
            #expect(ConfirmationQuestion.interfaceText(for: .wait(milliseconds: 1), context: c, language: lang) == expected[lang])
            #expect(ConfirmationQuestion.text(for: .wait(milliseconds: 1), context: c, preferredLanguages: ["en-US"]) == "Wait?")
        }
    }

    @Test func visualTranslationPreservesInertTargetAndRedactsPrivateValue() {
        let literalTarget = #"name-\(place)"#
        let field = element(.textField, label: literalTarget, app: Self.browser)
        for lang in InterfaceLanguage.allCases {
            let shown = ConfirmationQuestion.interfaceText(for: .setValue(field.id, value: "password: phrase-private"),
                context: context(Self.browser, element: field), language: lang)
            #expect(shown.contains(literalTarget))
            #expect(!shown.contains("phrase-private"))
            #expect(shown.contains("••••"))
        }
    }

    #if os(Windows)
    @Test func windowsPhysicalKeyNamesAreLocalizedOnlyOnTheCard() throws {
        let c = context(Self.browser, element: element(.button, label: nil, app: Self.browser))
        let back = Action.press(try KeyCombo(key: "delete"))
        let forward = Action.press(try KeyCombo(key: "forward-delete"))
        #expect(ConfirmationQuestion.interfaceText(for: back, context: c, language: .english).contains("Backspace"))
        #expect(ConfirmationQuestion.interfaceText(for: forward, context: c, language: .french).contains("Suppr"))
        #expect(ConfirmationQuestion.text(for: back, context: c, preferredLanguages: ["en-US"]).contains("Delete"))
    }
    #endif

    @Test func deleteKeyOnANoteNamesTheNote() throws {
        let question = Self.portuguese(
            for: .press(try KeyCombo(key: "delete")),
            context: context(Self.notes, element: noteRow)
        )
        #expect(question == "Apagar a nota “Teste Lumiere”?")
    }

    /// 6.1c: "executar a ação de acessibilidade Name:lixo Target:0x0 Selector:".
    @Test func appOwnTrashActionReadsAsDelete() {
        let question = Self.portuguese(
            for: .performElementAction(noteRow.id, name: "Name:lixo Target:0x0 Selector:(null)"),
            context: context(Self.notes, element: noteRow)
        )
        #expect(question == "Apagar a nota “Teste Lumiere”?")
    }

    @Test func anotherAppOwnActionIsNamedWithoutItsPlumbing() {
        let question = Self.portuguese(
            for: .performElementAction(noteRow.id, name: "Name:Fixar Target:0x0 Selector:(null)"),
            context: context(Self.notes, element: noteRow)
        )
        #expect(question == "Usar “Fixar” na nota “Teste Lumiere”?")
    }

    /// 7.2: "definir o valor de um campo em Ardia (Maria: página de teste de…".
    @Test func valueSaysWhatWhereAndInWhichApp() throws {
        let field = element(.textField, label: "Nome", app: Self.browser)
        let question = Self.portuguese(
            for: .setValue(field.id, value: "Maria"),
            context: context(
                Self.browser,
                element: field,
                url: URL(string: "https://exemplo.test/form"),
                windowTitle: "Maria: página de teste de formulário com um título comprido"
            )
        )
        #expect(question == "Escrever “Maria” no campo “Nome” em Ardia (exemplo.test)?")
    }

    @Test func onlyALongValueIsCut() {
        let field = element(.textArea, label: "Mensagem", app: Self.browser)
        let long = String(repeating: "palavra ", count: 30)
        let question = Self.portuguese(for: .setValue(field.id, value: long), context: context(Self.browser, element: field))
        #expect(question.hasPrefix("Escrever “palavra palavra"))
        #expect(question.contains("…” no campo “Mensagem” em Ardia?"))
        #expect(question.count < 100)
    }

    @Test func passwordValueIsNeverShown() {
        let field = element(.textField, label: "Senha", app: Self.browser)
        let question = Self.portuguese(
            for: .typeText(text: "hunter2", into: .element(field.id)),
            context: context(Self.browser, element: field, secure: true)
        )
        #expect(!question.contains("hunter2"))
        #expect(question == "Escrever um texto no campo “Senha” em Ardia?")
    }

    @Test func aSecretInTheValueIsRedacted() {
        let field = element(.textField, label: "Token", app: Self.browser)
        let secret = "sk-ant-api03-" + String(repeating: "a", count: 24)
        let question = Self.portuguese(for: .setValue(field.id, value: secret), context: context(Self.browser, element: field))
        #expect(!question.contains(secret))
    }

    /// 4.1: "pressionar return em Calculadora (Calculadora) – Editar campo".
    @Test func keyOnAFieldNamesTheField() throws {
        let field = element(.textField, label: "Editar campo", app: Self.calculator)
        let question = Self.portuguese(
            for: .press(try KeyCombo(key: "return")),
            context: context(Self.calculator, element: field, windowTitle: "Calculadora")
        )
        #expect(question == "Apertar Return no campo “Editar campo” em Calculadora?")
    }

    @Test func keyWithoutAKnownFieldSaysSo() throws {
        let question = Self.portuguese(for: .press(try KeyCombo(key: "a")), context: context(Self.calculator, element: nil))
        #expect(question == "Apertar A num campo de destino desconhecido em Calculadora?")
    }

    /// Upstream af1296e: on Windows/Linux the confirmation names the keys on the keyboard
    /// (Ctrl/Alt/Shift), not the Mac symbols; Command is typed as Ctrl there.
    @Test func modifierKeysAreNamedForThisKeyboard() throws {
        #if os(Windows)
        let (quitAll, save, close, all) = ("Ctrl+Shift+Q", "Ctrl+S", "Alt+F4", "Ctrl+Alt+Shift+X")
        #else
        let (quitAll, save, close, all) = ("⇧⌘Q", "⌘S", "⌥F4", "⌃⌥⇧X")
        #endif
        #expect(Self.portuguese(
            for: .press(try KeyCombo(key: "q", modifiers: [.command, .shift])),
            context: context(Self.calculator, element: nil)
        ).hasPrefix("Apertar \(quitAll)"))
        #expect(Self.portuguese(
            for: .press(try KeyCombo(key: "s", modifiers: [.command])),
            context: context(Self.notes, element: noteRow)
        ) == "Apertar \(save) na nota “Teste Lumiere”?")
        #expect(Self.portuguese(
            for: .press(try KeyCombo(key: "f4", modifiers: [.option])),
            context: context(Self.calculator, element: nil)
        ).hasPrefix("Apertar \(close)"))
        #expect(Self.portuguese(
            for: .press(try KeyCombo(key: "x", modifiers: [.control, .option, .shift])),
            context: context(Self.calculator, element: nil)
        ).hasPrefix("Apertar \(all)"))
        #if os(Windows)
        for (command, label) in [("cmd+up", "Ctrl+Home"), ("cmd+down", "Ctrl+End"),
                                 ("cmd+q", "Alt+F4"), ("cmd+ctrl+f", "F11")] {
            let action = try #require(Action(line: "press " + command))
            #expect(Self.portuguese(for: action, context: context(Self.calculator, element: nil)).hasPrefix("Apertar " + label))
        }
        for key in ["m", "h"] {
            let action = Action.press(try KeyCombo(key: key, modifiers: [.command]))
            #expect(Self.portuguese(for: action, context: context(Self.calculator, element: nil)) == "Minimizar a janela em primeiro plano em Calculadora?")
            #expect(ConfirmationQuestion.text(for: action, context: context(Self.calculator, element: nil), preferredLanguages: ["en-US"]) == "Minimise the foreground window in Calculadora?")
        }
        #endif
    }

    @Test func clickNamesTheButton() {
        let button = element(.button, label: "Enviar", app: Self.browser)
        let question = Self.portuguese(
            for: .click(target: .element(button.id), button: .left, count: 1),
            context: context(Self.browser, element: button)
        )
        #expect(question == "Clicar no botão “Enviar” em Ardia?")
    }

    @Test func theSameQuestionsInEnglish() throws {
        func english(_ action: Action, _ context: SafetyContext) -> String {
            ConfirmationQuestion.text(for: action, context: context, preferredLanguages: ["en-US"])
        }
        #expect(english(.press(try KeyCombo(key: "delete")), context(Self.notes, element: noteRow)) == "Delete the note “Teste Lumiere”?")
        let button = element(.button, label: "Send", app: Self.browser)
        #expect(english(.click(target: .element(button.id), button: .left, count: 1), context(Self.browser, element: button))
            == "Click the “Send” button in Ardia?")
        let field = element(.textField, label: "Name", app: Self.browser)
        #expect(english(.setValue(field.id, value: "Ana"), context(Self.browser, element: field))
            == "Type “Ana” in the “Name” field in Ardia?")
        #expect(english(.press(try KeyCombo(key: "a")), context(Self.calculator, element: nil))
            == "Press A in an unknown target field in Calculadora?")
        #expect(english(.openApplication(name: "Ardia"), context(Self.browser, element: nil)) == "Open the app Ardia?")
    }

    /// A model's Delete on a note the person did not ask to delete: asked, in plain words, at medium risk.
    @Test func gateAsksThePlainQuestionWhenItConfirms() throws {
        let evaluation = SafetyGate().evaluate(
            step: ActionStep(id: UUID(), action: .press(try KeyCombo(key: "delete")), origin: .planner),
            context: context(Self.notes, element: noteRow),
            taint: .clean,
            asksBefore: [.deletePermanently, .passwordManagersAndInstallers],
            requestText: "organiza as minhas notas"
        )
        #expect(evaluation.verdict == .confirm)
        #expect(evaluation.risk == .medium)
        #expect(evaluation.summary == localizedText("Apagar a nota “Teste Lumiere”?", "Delete the note “Teste Lumiere”?"))
    }

    /// "apaga a nota Teste Lumiere": a recoverable deletion the person asked for goes without a question
    /// (product decision of 20/12/2026); the deleting-key guard decides where the key may land.
    @Test func deletionThePersonAskedForIsNotAskedAgain() throws {
        let evaluation = SafetyGate().evaluate(
            step: ActionStep(id: UUID(), action: .press(try KeyCombo(key: "delete")), origin: .planner),
            context: context(Self.notes, element: noteRow),
            taint: .clean,
            asksBefore: [.deletePermanently, .passwordManagersAndInstallers],
            requestText: "apaga a nota Teste Lumiere"
        )
        #expect(evaluation.verdict == .allow)
        #expect(evaluation.risk == .medium)
    }

    /// In a text field Delete removes a letter: low risk, as before.
    @Test func deleteInATextFieldStaysLow() throws {
        let field = element(.textArea, label: "Editor", app: Self.notes)
        let evaluation = SafetyGate().evaluate(
            step: ActionStep(id: UUID(), action: .press(try KeyCombo(key: "delete")), origin: .planner),
            context: context(Self.notes, element: field),
            taint: .clean
        )
        #expect(evaluation.risk == .low)
    }
}
