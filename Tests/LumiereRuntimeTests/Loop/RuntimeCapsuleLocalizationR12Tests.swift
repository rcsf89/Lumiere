import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime

@Suite("R12 Windows capsule display localization")
struct RuntimeCapsuleLocalizationR12Tests {
    /// Distinct wire variants, deliberately hostile-looking fixture payloads.
    /// No action is executed. The presentation value retains only the verb.
    @Test(arguments: InterfaceLanguage.allCases)
    func allActionCaptionsIgnoreAllAssociatedValues(language: InterfaceLanguage) throws {
        let marker = "R12-PRIVATE-FIXTURE"
        let pt = Point(x: 8947, y: 6801)
        let id = ElementID(rawValue: marker)
        let app = AppRef(bundleID: marker, name: marker, pid: 9567)
        let url = try #require(URL(string: "https://example.invalid/\(marker)?never-send"))
        let pairs: [(Action, RuntimeActionCaption)] = [
            (.click(target: .element(id), button: .right, count: 2), .click),
            (.moveMouse(to: pt), .moveMouse), (.drag(from: pt, to: pt), .drag),
            (.scroll(target: .element(id), dx: 8849, dy: -9217), .scroll),
            (.typeText(text: marker, into: .element(id)), .typeText),
            (.press(try KeyCombo(key: "z", modifiers: [.control, .shift])), .press),
            (.openApplication(name: marker), .openApplication), (.openURL(url), .openURL),
            (.activate(app), .activate), (.performElementAction(id, name: marker), .performElementAction),
            (.setValue(id, value: marker), .setValue), (.wait(milliseconds: 4508), .wait)
        ]
        #expect(pairs.count == RuntimeActionCaption.allCases.count)
        var shown = Set<String>()
        for (action, expected) in pairs {
            let caption = RuntimeActionCaption(action: action)
            #expect(caption == expected)
            let label = caption.text(for: language)
            #expect(shown.insert(label).inserted)
            #expect(!label.isEmpty && label.count < 64)
            for forbidden in [marker, "https://", "8947", "8849", "9567", "4508", "ctrl+", "@"] {
                #expect(!label.contains(forbidden))
            }
        }
        // A text-bearing action with different data and no element must leak
        // neither the data nor its length in this passive progress surface.
        #expect(RuntimeActionCaption(action: .typeText(text: "", into: nil)).text(for: language) ==
                RuntimeActionCaption(action: .typeText(text: marker, into: .focused)).text(for: language))
    }

    @Test(arguments: InterfaceLanguage.allCases)
    func unknownRequestHasOneInertBoundedExcerpt(language: InterfaceLanguage) {
        let marker = "r12{code}%s"
        let phrase = RuntimeHeardRequestNotice(heard: " \r\n\u{202e}\(marker)\u{2069}\u{85}ok ")
        #expect(phrase.excerpt == "\(marker) ok")
        let shown = phrase.text(for: language)
        #expect(shown.components(separatedBy: phrase.excerpt).count == 2)
        #expect(!shown.contains("\r") && !shown.contains("\n") && !shown.contains("\u{202e}"))
        let none = RuntimeHeardRequestNotice(heard: "\t \n \u{202e}")
        #expect(none.excerpt.isEmpty)
        #expect(none.text(for: language) != shown)
        #expect(!none.text(for: language).isEmpty)
        #expect(Set(InterfaceLanguage.allCases.map { phrase.text(for: $0) }).count == 7)
        #expect(Set(InterfaceLanguage.allCases.map { none.text(for: $0) }).count == 7)
    }

    @Test func excerptCapsLongInputsWithoutBreakingGraphemes() {
        let plain = RuntimeHeardRequestNotice(heard: String(repeating:"こ",count:90)).excerpt
        #expect(plain == String(repeating: "こ", count: 59) + "…")
        let capped = RuntimeHeardRequestNotice(heard:"e" + String(repeating:"\u{301}",count:2000)).excerpt
        #expect(capped.hasSuffix("…"))
        #expect(capped.unicodeScalars.count <= 241)
        #expect(capped.count <= 60)
        #expect(RuntimeHeardRequestNotice(heard:String(repeating:"空",count:60)).excerpt.count == 60)
    }

    @Test(arguments: [
        (InterfaceLanguage.portuguese,"O menu já estava aberto. Não alterei nada.","O menu já estava fechado. Não alterei nada."),
        (.english,"The menu was already open. I did not change anything.","The menu was already closed. I did not change anything."),
        (.spanish,"El menú ya estaba abierto. No he cambiado nada.","El menú ya estaba cerrado. No he cambiado nada."),
        (.french,"Le menu était déjà ouvert. Je n’ai rien modifié.","Le menu était déjà fermé. Je n’ai rien modifié."),
        (.german,"Das Menü war bereits geöffnet. Ich habe nichts geändert.","Das Menü war bereits geschlossen. Ich habe nichts geändert."),
        (.japanese,"メニューはすでに開いていました。何も変更していません。","メニューはすでに閉じていました。何も変更していません。"),
        (.chinese,"菜单原本已打开。未做任何更改。","菜单原本已关闭。未做任何更改。")
    ])
    func menuNoopNeverDescribesAnItemSelection(language: InterfaceLanguage, open: String, closed: String) {
        #expect(RuntimeInterfaceNotice.menuAlreadyExpanded.text(for: language) == open)
        #expect(RuntimeInterfaceNotice.menuAlreadyCollapsed.text(for: language) == closed)
        let selection = RuntimeInterfaceNotice.selectionAlreadySatisfied.text(for: language)
        #expect(open != closed && open != selection && closed != selection)
    }

    /// Check the two outcomes most likely to be conflated: the written
    /// part was completed, whereas the next step was not. No rerun claim.
    @Test(arguments: [
        (InterfaceLanguage.portuguese,"Escrevi o texto, mas o passo seguinte falhou."),
        (.english,"I wrote the text, but the next step failed."),
        (.spanish,"He escrito el texto, pero el paso siguiente ha fallado."),
        (.french,"J’ai saisi le texte, mais l’étape suivante a échoué."),
        (.german,"Der Text wurde eingegeben, aber der nächste Schritt ist fehlgeschlagen."),
        (.japanese,"テキストは入力しましたが、その次の手順に失敗しました。"),
        (.chinese,"文本已输入，但下一步失败了。")
    ])
    func followingWriteDoesNotEraseFirstEffect(language: InterfaceLanguage, label: String) {
        #expect(RuntimeInterfaceNotice.failedFollowingWrite.text(for: language) == label)
    }
}
