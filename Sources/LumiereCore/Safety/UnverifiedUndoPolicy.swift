import Foundation

/// A keyboard application's undo stack is not the assistant's journal. This policy is used on Windows
/// while there is no verified, generation-bound rollback provider; it never recognises a shortcut
/// or labelled control as proof that a previous effect can be restored.
public enum UnverifiedUndoPolicy {
    public static let refusalMessage = "Não consigo verificar que alteração seria desfeita ou refeita nesta aplicação. Não executei o comando Desfazer ou Refazer. Usa a opção Desfazer ou Refazer da própria aplicação, se estiver disponível e corresponder à alteração que pretendes."

    public static func isShortcut(_ combo: KeyCombo) -> Bool {
        let key = combo.key.lowercased()
        let ctrl = combo.modifiers.contains(.command) || combo.modifiers.contains(.control)
        if ctrl && ["z", "y"].contains(key) { return true }
        // The shared canonical key "delete" is Windows Backspace, unlike forward-delete.
        return combo.modifiers.contains(.option) && ["delete", "backspace"].contains(key)
    }

    /// Requests to restore the previous effect, not questions about what Undo means, typing a word,
    /// browser Back, or broadly asking to redo an unrelated task.
    public static func isExplicitRequest(_ text: String) -> Bool {
        var words = TextNormalizer.normalize(text).split(separator: " ").map(String.init)
        if words.first == "lumiere" || words.first == "doty" { words.removeFirst() }
        if words.first == "podes" || words.first == "please" { words.removeFirst() }
        if words.first == "agora" { words.removeFirst() }
        if words.starts(with: ["por", "favor"]) { words.removeFirst(2) }
        if Array(words.suffix(2)) == ["por", "favor"] { words.removeLast(2) }
        let phrase = words.joined(separator: " ")
        let shortcuts = ["ctrl z", "control z", "cmd z", "ctrl shift z", "control shift z", "cmd shift z",
                         "ctrl y", "control y", "cmd y", "alt backspace"]
        if shortcuts.contains(where: {
            phrase == $0 || phrase == "carrega em " + $0 || phrase == "prime " + $0 || phrase == "press " + $0
        }) { return true }
        if ["desfaz", "desfaca", "desfazer", "desfaiz", "undo", "desfaz isso", "desfaz isto", "undo that", "undo it",
            "refaz", "refaca", "refazer", "redo", "refaz isso", "refaz isto", "redo that", "redo it",
            "faz undo", "faz redo", "fazer undo", "fazer redo", "quero que desfacas a ultima alteracao",
            "quero que desfacas a ultima acao",
            "anula a ultima alteracao", "anula a ultima acao", "reverte a ultima alteracao", "reverte a ultima acao",
            "desfaz o que fizeste", "desfaz o que acabaste de fazer", "undo what you just did"].contains(phrase) {
            return true
        }
        let direct = ["desfaz ", "desfaca ", "desfazer ", "undo ", "refaz ", "redo "]
        return direct.contains(where: { phrase.hasPrefix($0 + "a ultima ") || phrase.hasPrefix($0 + "the last ") })
    }

    /// Label recogniser for ordinary action controls, not arbitrary document text containing "undo".
    public static func isHistoryControl(_ element: ScreenElement) -> Bool {
        let actionRoles: Set<ElementRole> = [.button, .menuItem, .popUpButton, .link]
        guard actionRoles.contains(element.role) else { return false }
        return [element.title, element.label].compactMap { $0 }.contains(where: isHistoryCommandName)
    }

    public static func isHistoryCommandName(_ name: String) -> Bool {
        let title = TextNormalizer.normalize(name)
        let prefixes = ["undo", "redo", "axundo", "axredo", "desfazer", "desfaz", "desfaca", "refazer", "refaz", "anular alteracao"]
        return prefixes.contains { title == $0 || title.hasPrefix($0 + " ") }
    }

    /// The clicked label may be nested below a button; consult only its proven ancestry in this snapshot.
    public static func attemptsHistoryAction(_ action: Action, target: ScreenElement?, snapshot: AccessibilitySnapshot?) -> Bool {
        if case let .press(combo) = action, isShortcut(combo) { return true }
        if case let .performElementAction(_, name) = action, isHistoryCommandName(name) { return true }
        switch action {
        case .click, .performElementAction: break
        case let .press(combo) where ["return", "enter", "space"].contains(combo.key): break
        default: return false
        }
        var candidate = target
        var visited = Set<ElementID>()
        while let element = candidate, visited.insert(element.id).inserted {
            if isHistoryControl(element) { return true }
            candidate = element.parent.flatMap { parent in snapshot?.elements.first { $0.id == parent } }
        }
        return false
    }
}
