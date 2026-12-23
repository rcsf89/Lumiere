import Foundation
import Testing
@testable import VersaillesCore

@Suite("An application history stack is not verified undo")
struct UnverifiedUndoPolicyTests {
    @Test("Reject canonical Ctrl or Command history shortcuts, including Windows Alt Backspace")
    func historyShortcuts() throws {
        let shortcuts: [(String, Set<Modifier>)] = [
            ("z", [.control]), ("z", [.command]), ("z", [.command, .shift]),
            ("y", [.control]), ("delete", [.option])
        ]
        for (key, modifiers) in shortcuts {
            #expect(UnverifiedUndoPolicy.isShortcut(try KeyCombo(key: key, modifiers: modifiers)))
        }
        #expect(!UnverifiedUndoPolicy.isShortcut(try KeyCombo(key: "z")))
        #expect(!UnverifiedUndoPolicy.isShortcut(try KeyCombo(key: "delete", modifiers: [.control])))
        #expect(!UnverifiedUndoPolicy.isShortcut(try KeyCombo(key: "left", modifiers: [.option])))
    }

    @Test("Recognise explicit Portuguese commands without treating quoted text or a new draft as undo")
    func directRequests() {
        for request in ["Desfaz!", "Desfaz a última alteração.", "Podes desfazer a última ação, por favor?",
                        "Anula a última alteração", "refaz isso", "Undo that", "Carrega em Ctrl+Z", "Ctrl+Y"] {
            #expect(UnverifiedUndoPolicy.isExplicitRequest(request))
        }
        for request in ["Escreve undo", "O que significa desfazer?", "Refaz o relatório",
                        "Volta à página anterior", "Fecha a caixa de confirmação"] {
            #expect(!UnverifiedUndoPolicy.isExplicitRequest(request))
        }
    }

    @Test("Nested UI labels of an Undo button are refused, normal text and Back remain usable")
    func undoControlAncestry() {
        let button = ScreenElement(id: ElementID(rawValue: "b"), role: .button, rawRole: "AXButton", title: "Desfazer escrita")
        let nested = ScreenElement(id: ElementID(rawValue: "label"), role: .staticText, rawRole: "AXStaticText",
                                   title: "Undo", parent: button.id, depth: 1)
        let text = ScreenElement(id: ElementID(rawValue: "text"), role: .staticText, rawRole: "AXStaticText", title: "Undo")
        let back = ScreenElement(id: ElementID(rawValue: "back"), role: .button, rawRole: "AXButton", title: "Voltar")
        let tree = AccessibilitySnapshot(app: AppRef(name: "Synthetic", pid: 10),
                                         elements: [button, nested, text, back], capturedAt: Date())
        #expect(UnverifiedUndoPolicy.attemptsHistoryAction(.click(target: .element(nested.id), button: .left, count: 1),
                                                            target: nested, snapshot: tree))
        #expect(!UnverifiedUndoPolicy.attemptsHistoryAction(.click(target: .element(text.id), button: .left, count: 1),
                                                            target: text, snapshot: tree))
        #expect(!UnverifiedUndoPolicy.isHistoryControl(back))
        #expect(!UnverifiedUndoPolicy.attemptsHistoryAction(.typeText(text: "undo", into: .focused), target: text, snapshot: tree))
    }
}
