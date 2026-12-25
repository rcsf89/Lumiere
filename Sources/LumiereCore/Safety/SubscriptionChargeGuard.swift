import Foundation

/// Local evidence only. A follow request is not permission to start a paid subscription.
enum SubscriptionChargeGuard {
    static func activatesPaidControl(_ action: Action, target: TargetContext) -> Bool {
        guard let element = target.element,
              [.button, .link, .menuItem, .popUpButton, .checkbox, .radio].contains(element.role) else { return false }
        switch action {
        case .click: break
        case let .performElementAction(_, name):
            guard ["axpress", "axconfirm", "axpick", "invoke", "uia.invoke", "toggle", "select"]
                .contains(name.lowercased()) else { return false }
        case let .press(key):
            guard key.modifiers.isEmpty, ["return", "enter", "space"].contains(key.key) else { return false }
        default: return false
        }
        let names = [element.label, element.title].compactMap { $0 }
        guard names.contains(where: {
            $0.range(of: follow, options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]) != nil
        }) else { return false }
        let evidence = (names + [element.value, element.help].compactMap { $0 }).joined(separator: " ")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_PT"))
        // No price is inferred from a follower count. A payment method alone may be an account name.
        if evidence.range(of: amount, options: .regularExpression) != nil
            || evidence.range(of: billing, options: .regularExpression) != nil { return true }
        // A bare subscribe button can inherit the charge stated in its enclosing dialog.
        guard let dialog = target.dialogText else { return false }
        let terms = dialog.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_PT"))
        return terms.range(of: billing, options: .regularExpression) != nil
            || (terms.range(of: amount, options: .regularExpression) != nil
                && terms.range(of: #"(?:(?:/|por\s+|per\s+)(?:\s*)(?:mes|ano|month|year)|\b(?:mensal|anual|monthly|yearly)\b)"#, options: .regularExpression) != nil)
    }

    private static let follow = #"^\s*(?:(?:click\s+to|clica\s+para)\s+)?(?:follow|subscribe|join|seguir|segue|subscrever|subscreve|assinar|aderir|inscrever(?:-se)?)\b"#
    private static let amount = #"(?:\p{Sc}\s*\d|\b(?:eur|usd|gbp)\s*\d|\d[\d.,]*\s*(?:\p{Sc}|euros?\b|eur\b|usd\b|gbp\b|dollars?\b))"#
    private static let billing = #"\b(?:mensalidade|anuidade|debito direto|direct debit|paid subscription|subscricao paga|a pagar|pagamento recorrente|recurring payment|monthly fee|annual fee|(?:com|via|with)\s+(?:mb\s?way|paypal|cartao|credit card))\b"#
}

/// A confirmation may quote text from any app. If a field explicitly assigns a password,
/// mask the whole field before cutting it rather than guessing where a multiword secret ends.
enum ConfirmationCredentialText {
    static func hidden(_ text: String) -> String {
        let marker = #"\b(?:palavras?[\s\p{Pd}]+passe|senhas?|passwords?|passphrases?|passcodes?|pin|c[oó]digo\s+de\s+(?:acesso|seguran[cç]a|verifica[cç][aã]o|confirma[cç][aã]o))\s*(?:[:=]|\b(?:é|era|são|is|was|are)\b)"#
        return text.range(of: marker, options: [.regularExpression, .caseInsensitive]) == nil ? text : "••••"
    }
}
