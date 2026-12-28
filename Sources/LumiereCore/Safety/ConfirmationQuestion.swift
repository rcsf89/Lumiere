import Foundation

/// The question a confirmation asks, in plain words: what will be done, to which item, with which value.
///
/// The retest of 21/12/2026 (M10) read "executar a ação de acessibilidade Name:lixo Target:0x0 Selector:",
/// "definir o valor de um campo em Ardia (Maria: página de teste de…" and "pressionar delete em Notas": the raw
/// action, a window title cut in the middle, and never the item or the value. Now: "Apagar a nota “Teste
/// Lumiere”?", "Escrever “Maria” no campo “Nome” em Ardia?". Only a long value is cut, and a value bound for a
/// password field is never shown. The whole question goes through `PrivacyRedactor`.
public enum ConfirmationQuestion {
    /// Longest value shown before it is cut.
    static let valueLimit = 40
    /// Longest item name shown before it is cut.
    static let nameLimit = 60

    public static func text(
        for action: Action, context: SafetyContext, preferredLanguages languages: [String] = Locale.preferredLanguages
    ) -> String {
        let question = localizedText("pt", "en", languages) == "pt"
            ? portuguese(action, context: context) : english(action, context: context)
        let redacted = PrivacyRedactor().redactText(question).text
        guard SubscriptionChargeGuard.activatesPaidControl(action, target: context.target) else { return redacted }
        return localizedText("Esta subscrição pode ter custos. ", "This subscription may incur a charge. ", languages) + redacted
    }

    /// Localized, visual-only question. The original summary and every spoken approval term
    /// are generated separately. Never translate or look up a title, target or value supplied
    /// by the user or by a window. Only developer-authored templates are localized.
    public static func interfaceText(
        for action: Action, context: SafetyContext, language: InterfaceLanguage = .current()
    ) -> String {
        let wording = VisualWording(language: language)
        let question = english(action, context: context, wording: wording)
        let prefix = SubscriptionChargeGuard.activatesPaidControl(action, target: context.target)
            ? wording.word("This subscription may incur a charge. ") : ""
        return PrivacyRedactor().redactText(prefix + question).text
    }

    /// The same structural construction for the existing English speech path and for the
    /// localized card. Legacy spelling and spacing stay byte-for-byte unchanged, including
    /// when a platform uses a different word for a physical key.
    private struct VisualWording {
        let language: InterfaceLanguage?
        static let legacy = VisualWording(language: nil)

        func word(_ source: String) -> String {
            guard let language else { return source }
            return InterfaceText.localized(source, language: language)
        }

        func phrase(_ source: String, _ fields: [(String, String)]) -> String {
            let arguments = Dictionary(fields, uniquingKeysWith: { first, _ in first })
            guard let language else { return InterfaceText.filling(source, arguments: arguments) }
            return InterfaceText.formatted(source, arguments: arguments, language: language)
        }
    }

    private static func portuguese(_ action: Action, context: SafetyContext) -> String {
        let target = context.target
        var item = Item(target: target)
        if item.named == nil, target.element == nil, SafetyTextAnalysis.isFocusedKeyboardAction(action) {
            // The field that would take the keys is not known: say so, it is why this is asked.
            item.named = "um campo de destino desconhecido"
        }
        let place = placeName(target)
        let inPlace = place.map { " em \($0)" } ?? ""
        let showsValue = !SafetyTextAnalysis.isSecureTextField(target) && !target.isFocusedElementSecure

        switch action {
        case let .press(combo) where combo.key == "delete" || combo.key == "forward-delete":
            if let named = item.named { return "Apagar \(named)\(item.impliesApplication ? "" : inPlace)?" }
            return "Apertar \(keyName(combo))\(inPlace)?"
        case let .press(combo):
            #if os(Windows)
            if isWindowMinimize(combo) { return "Minimizar a janela em primeiro plano\(inPlace)?" }
            #endif
            let on = item.named.map { " \(preposition(for: item))\($0)" } ?? ""
            return "Apertar \(keyName(combo))\(on)\(item.impliesApplication ? "" : inPlace)?"
        case let .click(_, button, count):
            let verb: String
            switch (button, count) {
            case (.left, 2): verb = "Clicar duas vezes"
            case (.right, _): verb = "Clicar com o botão direito"
            case (.middle, _): verb = "Clicar com o botão do meio"
            case (_, let n) where n > 2: verb = "Clicar \(n) vezes"
            default: verb = "Clicar"
            }
            let on = item.named.map { " \(preposition(for: item))\($0)" } ?? ""
            return "\(verb)\(on)\(item.impliesApplication ? "" : inPlace)\(answered(action, target))?"
        case let .typeText(text, _):
            let what = showsValue ? quoted(cut(text, limit: valueLimit)) ?? "um texto" : "um texto"
            let returns = SafetyTextAnalysis.returnKeyCount(in: text)
            let then = returns == 0 ? "" : returns == 1 ? " e apertar Return" : " e apertar Return \(returns) vezes"
            let into = item.named.map { " \(preposition(for: item))\($0)" } ?? ""
            return "Escrever \(what)\(into)\(inPlace)\(then)?"
        case let .setValue(_, value):
            let what = showsValue ? quoted(cut(value, limit: valueLimit)) ?? "um valor vazio" : "um valor"
            let into = item.named.map { " \(preposition(for: item))\($0)" } ?? " num campo"
            return "Escrever \(what)\(into)\(inPlace)?"
        case let .performElementAction(_, name):
            let actionName = elementActionName(name)
            if deletes(actionName) {
                if let named = item.named { return "Apagar \(named)\(item.impliesApplication ? "" : inPlace)?" }
                return "Apagar um item\(inPlace)?"
            }
            let on = item.named.map { " \(preposition(for: item))\($0)" } ?? ""
            switch actionName {
            case "AXPress", "AXConfirm", "AXPick", nil:
                return "Clicar\(on)\(item.impliesApplication ? "" : inPlace)?"
            case "AXShowMenu":
                return "Abrir o menu\(item.named.map { " de \($0)" } ?? "")\(inPlace)?"
            case "AXIncrement":
                return "Aumentar\(item.named.map { " \($0)" } ?? " o valor")\(inPlace)?"
            case "AXDecrement":
                return "Diminuir\(item.named.map { " \($0)" } ?? " o valor")\(inPlace)?"
            case "AXCancel":
                return "Cancelar\(item.named.map { " \($0)" } ?? "")\(inPlace)?"
            case let custom?:
                return "Usar “\(custom)”\(on)\(item.impliesApplication ? "" : inPlace)?"
            }
        case let .openURL(url):
            if let host = url.host, !host.isEmpty { return "Abrir o site \(host)?" }
            return "Abrir um endereço?"
        case .drag:
            return "Arrastar\(item.named.map { " \($0)" } ?? "")\(inPlace)?"
        case .scroll:
            return "Rolar\(inPlace)?"
        case .moveMouse:
            return "Mover o cursor\(inPlace)?"
        case let .activate(app):
            return "Trazer o app \(cut(app.name, limit: nameLimit) ?? "pedido") para a frente?"
        case let .openApplication(name):
            return "Abrir o app \(cut(name, limit: nameLimit) ?? "pedido")?"
        case .wait:
            return "Aguardar?"
        }
    }

    /// What the click answers, when the button does not say it: ", em resposta a “Excluir permanentemente 340 itens?”".
    private static func answered(_ action: Action, _ target: TargetContext) -> String {
        guard DialogPurpose.of(action, target: target) != nil, let text = cut(target.dialogText, limit: dialogLimit) else { return "" }
        return ", em resposta a “\(text)”"
    }

    /// Use the same typed arguments for legacy English speech and localized cards.
    private static func english(_ action: Action, context: SafetyContext, wording: VisualWording = .legacy) -> String {
        let target = context.target
        let item = EnglishItem(action: action, target: target, wording: wording)
        let named = item.named
        let anyPlace = placeName(target).map { wording.phrase(#" in \($0)"#, [(#"\($0)"#, $0)]) } ?? ""
        let place = item.impliesApplication ? "" : anyPlace
        let showsValue = !SafetyTextAnalysis.isSecureTextField(target) && !target.isFocusedElementSecure

        switch action {
        case let .press(combo) where combo.key == "delete" || combo.key == "forward-delete":
            if let named { return wording.phrase(#"Delete \(named)\(place)?"#, [(#"\(named)"#, named), (#"\(place)"#, place)]) }
            return wording.phrase(#"Press \(keyName(combo, english: true))\(anyPlace)?"#, [(#"\(keyName(combo, english: true))"#, keyName(combo, english: true, wording: wording)), (#"\(anyPlace)"#, anyPlace)])
        case let .press(combo):
            #if os(Windows)
            if isWindowMinimize(combo) { return wording.phrase(#"Minimise the foreground window\(anyPlace)?"#, [(#"\(anyPlace)"#, anyPlace)]) }
            #endif
            return wording.phrase(#"Press \(keyName(combo, english: true))\(named.map { " in \($0)" } ?? "")\(place)?"#, [(#"\(keyName(combo, english: true))"#, keyName(combo, english: true, wording: wording)), (#"\(named.map { " in \($0)" } ?? "")"#, named.map { wording.phrase(#" in \($0)"#, [(#"\($0)"#, $0)]) } ?? ""), (#"\(place)"#, place)])
        case let .click(_, button, count):
            let verb = switch (button, count) {
            case (.left, 2): wording.word("Double-click")
            case (.right, _): wording.word("Right-click")
            case (.middle, _): wording.word("Middle-click")
            default: wording.word("Click")
            }
            let times = count > 2 && button == .left ? wording.phrase(#" \(count) times"#, [(#"\(count)"#, String(count))]) : ""
            let answer = DialogPurpose.of(action, target: target) == nil ? nil : cut(target.dialogText, limit: dialogLimit)
            return wording.phrase(#"\(verb)\(named.map { " \($0)" } ?? "")\(place)\(times)\(answer.map { ", answering “\($0)”" } ?? "")?"#, [(#"\(verb)"#, verb), (#"\(named.map { " \($0)" } ?? "")"#, named.map { wording.phrase(#" \($0)"#, [(#"\($0)"#, $0)]) } ?? ""), (#"\(place)"#, place), (#"\(times)"#, times), (#"\(answer.map { ", answering “\($0)”" } ?? "")"#, answer.map { wording.phrase(#", answering “\($0)”"#, [(#"\($0)"#, $0)]) } ?? "")])
        case let .typeText(text, _):
            let what = showsValue ? quoted(cut(text, limit: valueLimit)) ?? wording.word("some text") : wording.word("some text")
            let returns = SafetyTextAnalysis.returnKeyCount(in: text)
            let then = returns == 0 ? "" : returns == 1 ? wording.word(" and press Return") : wording.phrase(#" and press Return \(returns) times"#, [(#"\(returns)"#, String(returns))])
            return wording.phrase(#"Type \(what)\(named.map { " in \($0)" } ?? "")\(anyPlace)\(then)?"#, [(#"\(what)"#, what), (#"\(named.map { " in \($0)" } ?? "")"#, named.map { wording.phrase(#" in \($0)"#, [(#"\($0)"#, $0)]) } ?? ""), (#"\(anyPlace)"#, anyPlace), (#"\(then)"#, then)])
        case let .setValue(_, value):
            // Not "an empty value": the spoken answer reads "empty" as a deletion.
            let what = showsValue ? quoted(cut(value, limit: valueLimit)) ?? wording.word("a blank value") : wording.word("a value")
            return wording.phrase(#"Type \(what) in \(named ?? "a field")\(anyPlace)?"#, [(#"\(what)"#, what), (#"\(named ?? "a field")"#, named ?? wording.word("a field")), (#"\(anyPlace)"#, anyPlace)])
        case let .performElementAction(_, name):
            let actionName = elementActionName(name)
            if deletes(actionName) {
                return wording.phrase(#"Delete \(named ?? "an item")\(place)?"#, [(#"\(named ?? "an item")"#, named ?? wording.word("an item")), (#"\(place)"#, place)])
            }
            switch actionName {
            case "AXPress", "AXConfirm", "AXPick", nil:
                return wording.phrase(#"Click\(named.map { " \($0)" } ?? "")\(place)?"#, [(#"\(named.map { " \($0)" } ?? "")"#, named.map { wording.phrase(#" \($0)"#, [(#"\($0)"#, $0)]) } ?? ""), (#"\(place)"#, place)])
            case "AXShowMenu":
                return wording.phrase(#"Open the menu\(named.map { " of \($0)" } ?? "")\(anyPlace)?"#, [(#"\(named.map { " of \($0)" } ?? "")"#, named.map { wording.phrase(#" of \($0)"#, [(#"\($0)"#, $0)]) } ?? ""), (#"\(anyPlace)"#, anyPlace)])
            case "AXIncrement":
                return wording.phrase(#"Increase \(named ?? "the value")\(anyPlace)?"#, [(#"\(named ?? "the value")"#, named ?? wording.word("the value")), (#"\(anyPlace)"#, anyPlace)])
            case "AXDecrement":
                return wording.phrase(#"Decrease \(named ?? "the value")\(anyPlace)?"#, [(#"\(named ?? "the value")"#, named ?? wording.word("the value")), (#"\(anyPlace)"#, anyPlace)])
            case "AXCancel":
                return wording.phrase(#"Cancel\(named.map { " \($0)" } ?? "")\(anyPlace)?"#, [(#"\(named.map { " \($0)" } ?? "")"#, named.map { wording.phrase(#" \($0)"#, [(#"\($0)"#, $0)]) } ?? ""), (#"\(anyPlace)"#, anyPlace)])
            case let custom?:
                return wording.phrase(#"Use “\(custom)”\(named.map { " on \($0)" } ?? "")\(place)?"#, [(#"\(custom)"#, custom), (#"\(named.map { " on \($0)" } ?? "")"#, named.map { wording.phrase(#" on \($0)"#, [(#"\($0)"#, $0)]) } ?? ""), (#"\(place)"#, place)])
            }
        case let .openURL(url):
            if let host = url.host, !host.isEmpty { return wording.phrase(#"Open the website \(host)?"#, [(#"\(host)"#, host)]) }
            return wording.word("Open an address?")
        case .drag:
            return wording.phrase(#"Drag\(named.map { " \($0)" } ?? "")\(anyPlace)?"#, [(#"\(named.map { " \($0)" } ?? "")"#, named.map { wording.phrase(#" \($0)"#, [(#"\($0)"#, $0)]) } ?? ""), (#"\(anyPlace)"#, anyPlace)])
        case .scroll:
            return wording.phrase(#"Scroll\(anyPlace)?"#, [(#"\(anyPlace)"#, anyPlace)])
        case .moveMouse:
            return wording.phrase(#"Move the pointer\(anyPlace)?"#, [(#"\(anyPlace)"#, anyPlace)])
        case let .activate(app):
            return wording.phrase(#"Bring \(cut(app.name, limit: nameLimit).map { "the app \($0)" } ?? "the requested app") to the front?"#, [(#"\(cut(app.name, limit: nameLimit).map { "the app \($0)" } ?? "the requested app")"#, cut(app.name, limit: nameLimit).map { wording.phrase(#"the app \($0)"#, [(#"\($0)"#, $0)]) } ?? wording.word("the requested app"))])
        case let .openApplication(name):
            return wording.phrase(#"Open \(cut(name, limit: nameLimit).map { "the app \($0)" } ?? "the requested app")?"#, [(#"\(cut(name, limit: nameLimit).map { "the app \($0)" } ?? "the requested app")"#, cut(name, limit: nameLimit).map { wording.phrase(#"the app \($0)"#, [(#"\($0)"#, $0)]) } ?? wording.word("the requested app"))])
        case .wait:
            return wording.word("Wait?")
        }
    }

    /// The target element in English: "the note “Shopping”", "the “Send” button".
    private struct EnglishItem {
        var named: String?
        var impliesApplication = false

        init(action: Action, target: TargetContext, wording: VisualWording) {
            guard let element = target.element else {
                if SafetyTextAnalysis.isFocusedKeyboardAction(action) { named = wording.word("an unknown target field") }
                return
            }
            guard let name = ConfirmationQuestion.cut(ConfirmationQuestion.name(of: element), limit: ConfirmationQuestion.nameLimit)
            else { return }
            let quotedName = wording.phrase(#"“\(name)”"#, [(#"\(name)"#, name)])
            switch element.role {
            case .row, .cell:
                let noun = target.app?.bundleID.flatMap { ConfirmationQuestion.englishItemNouns[$0.lowercased()] }.map { wording.word($0) }
                named = wording.phrase(#"the \(noun ?? "item") \(quotedName)"#, [(#"\(noun ?? "item")"#, noun ?? wording.word("item")), (#"\(quotedName)"#, quotedName)])
                impliesApplication = noun != nil
            case .textField, .textArea, .comboBox: named = wording.phrase(#"the \(quotedName) field"#, [(#"\(quotedName)"#, quotedName)])
            case .button: named = wording.phrase(#"the \(quotedName) button"#, [(#"\(quotedName)"#, quotedName)])
            case .link: named = wording.phrase(#"the \(quotedName) link"#, [(#"\(quotedName)"#, quotedName)])
            case .checkbox: named = wording.phrase(#"the \(quotedName) checkbox"#, [(#"\(quotedName)"#, quotedName)])
            case .menuItem: named = wording.phrase(#"the \(quotedName) menu item"#, [(#"\(quotedName)"#, quotedName)])
            case .tab: named = wording.phrase(#"the \(quotedName) tab"#, [(#"\(quotedName)"#, quotedName)])
            default: named = quotedName
            }
        }
    }


    private static let englishItemNouns: [String: String] = [
        "com.apple.notes": "note",
        "com.apple.reminders": "reminder",
        "com.apple.mail": "message",
    ]

    private static let dialogLimit = 90

    /// The target element as a phrase: "a nota “Teste Lumiere”", "o campo “Nome”", "o botão “Enviar”".
    struct Item {
        var named: String?
        /// The noun already says the app ("a nota" is Notes), so "em Notas" is left out.
        var impliesApplication = false

        init(target: TargetContext) {
            guard let element = target.element,
                  let name = ConfirmationQuestion.cut(ConfirmationQuestion.name(of: element), limit: ConfirmationQuestion.nameLimit)
            else { return }
            let quotedName = "“\(name)”"
            switch element.role {
            case .row, .cell:
                if let noun = ConfirmationQuestion.itemNoun(for: target.app) {
                    named = "\(noun) \(quotedName)"
                    impliesApplication = true
                } else {
                    named = "o item \(quotedName)"
                }
            case .textField, .textArea, .comboBox:
                named = "o campo \(quotedName)"
            case .button: named = "o botão \(quotedName)"
            case .link: named = "o link \(quotedName)"
            case .checkbox: named = "a caixa \(quotedName)"
            case .menuItem: named = "o item de menu \(quotedName)"
            case .tab: named = "a aba \(quotedName)"
            default: named = quotedName
            }
        }
    }

    /// "no campo", "na nota", "em “Enviar”": the contraction that goes before the item phrase.
    private static func preposition(for item: Item) -> String {
        guard let named = item.named else { return "" }
        if named.hasPrefix("o ") || named.hasPrefix("a ") { return "n" }
        if named.hasPrefix("um ") { return "n" }
        return "em "
    }

    /// What names an element on screen, in the order a person reads it.
    public static func name(of element: ScreenElement) -> String? {
        for candidate in [element.label, element.title, element.placeholder] {
            if let candidate, !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return candidate }
        }
        switch element.role {
        case .staticText, .row, .cell:
            return element.value
        default:
            return nil
        }
    }

    /// Apps whose list items have a name of their own, keyed by lowercased bundle identifier.
    private static let itemNouns: [String: String] = [
        "com.apple.notes": "a nota",
        "com.apple.reminders": "o lembrete",
        "com.apple.mail": "a mensagem",
    ]

    static func itemNoun(for app: AppRef?) -> String? {
        app?.bundleID.flatMap { itemNouns[$0.lowercased()] }
    }

    /// Where it happens: the app, and the site for a web page. Never the window title, which can be anything.
    private static func placeName(_ target: TargetContext) -> String? {
        let app = target.app.flatMap { cut($0.name, limit: nameLimit) }
        let host = target.url?.host.flatMap { $0.isEmpty ? nil : $0 }
        switch (app, host) {
        case let (app?, host?): return "\(app) (\(host))"
        case let (app?, nil): return app
        case let (nil, host?): return host
        default: return nil
        }
    }

    /// "Name:lixo Target:0x0 Selector:(null)" (an app's own action, as macOS describes it) reads "lixo".
    static func elementActionName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("Name:") {
            var name = trimmed.dropFirst("Name:".count)
            if let end = name.range(of: " Target:") { name = name[..<end.lowerBound] }
            return cut(String(name), limit: nameLimit)
        }
        return cut(trimmed, limit: nameLimit)
    }

    private static let deletingActionWords = [
        "apagar", "apaga", "excluir", "exclui", "remover", "remove", "lixo", "lixeira", "delete", "trash", "eliminar",
    ]

    static func deletes(_ actionName: String?) -> Bool {
        guard let name = actionName.map(TextNormalizer.normalize) else { return false }
        return deletingActionWords.contains { name.contains($0) }
    }

    #if os(Windows)
    private static func isWindowMinimize(_ combo: KeyCombo) -> Bool {
        combo.modifiers == [.command] && ["m", "h"].contains(combo.key)
    }
    #endif

    private static func keyName(_ combo: KeyCombo, english: Bool = false, wording: VisualWording = .legacy) -> String {
        var parts: [String] = []
        var keyID = combo.key
        #if os(Windows)
        // Match WindowsInputDriver.windowsChord, including non-Ctrl shortcuts.
        var modifiers = combo.modifiers
        switch (keyID, modifiers) {
        case ("f", [.command, .control]): (keyID, modifiers) = ("f11", [])
        case ("q", [.command]): (keyID, modifiers) = ("f4", [.option])
        case ("up", [.command]): (keyID, modifiers) = ("home", [.control])
        case ("down", [.command]): (keyID, modifiers) = ("end", [.control])
        case ("left-bracket", [.command]): (keyID, modifiers) = ("left", [.option])
        case ("right-bracket", [.command]): (keyID, modifiers) = ("right", [.option])
        default: break
        }
        if !modifiers.isDisjoint(with: [.control, .command]) { parts.append("Ctrl+") }
        if modifiers.contains(.option) { parts.append("Alt+") }
        if modifiers.contains(.shift) { parts.append("Shift+") }
        #else
        if combo.modifiers.contains(.control) { parts.append("⌃") }
        if combo.modifiers.contains(.option) { parts.append("⌥") }
        if combo.modifiers.contains(.shift) { parts.append("⇧") }
        if combo.modifiers.contains(.command) { parts.append("⌘") }
        #endif
        let names: [String: String] = [
            "return": "Return", "enter": "Enter", "delete": "Delete", "forward-delete": english ? "Forward Delete" : "Delete para a frente",
            "escape": "Esc", "tab": "Tab", "space": english ? "Space" : "Espaço", "up": "↑", "down": "↓", "left": "←", "right": "→",
            "home": "Home", "end": "End", "page-up": "Page Up", "page-down": "Page Down",
        ]
        // Localize the display of known physical Windows keys only, never keyID or
        // modifier matching. An arbitrary user-supplied key is not a translation key.
        #if os(Windows)
        let key = names[keyID].map { wording.word($0) } ?? keyID.uppercased()
        #else
        let key = names[keyID] ?? keyID.uppercased()
        #endif
        return parts.isEmpty ? key : parts.joined() + key
    }

    private static func quoted(_ text: String?) -> String? {
        text.map { "“\($0)”" }
    }

    /// One line, no invisible characters, and at most `limit` characters, the cut marked with "…".
    static func cut(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let line = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let scalars = line.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x00AD, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x206F, 0xFEFF: false
            default: !CharacterSet.controlCharacters.contains(scalar)
            }
        }
        let clean = ConfirmationCredentialText.hidden(String(String.UnicodeScalarView(scalars)))
        guard !clean.isEmpty else { return nil }
        guard clean.count > limit else { return clean }
        return String(clean.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
