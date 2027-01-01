import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime

@Suite("Planner round policy")
struct PlannerRoundPolicyTests {
    @Test("Steps that need the screen they were planned on")
    func pointsAtEarlierScreen() throws {
        let element = ElementID(rawValue: "e4")
        #expect(PlannerRoundPolicy.pointsAtEarlierScreen(.click(target: .element(element), button: .left, count: 1)))
        #expect(PlannerRoundPolicy.pointsAtEarlierScreen(.click(target: .point(Point(x: 1, y: 2)), button: .left, count: 1)))
        #expect(PlannerRoundPolicy.pointsAtEarlierScreen(.typeText(text: "a", into: .element(element))))
        #expect(PlannerRoundPolicy.pointsAtEarlierScreen(.setValue(element, value: "a")))
        #expect(PlannerRoundPolicy.pointsAtEarlierScreen(.performElementAction(element, name: "AXPress")))
        #expect(PlannerRoundPolicy.pointsAtEarlierScreen(.drag(from: Point(x: 0, y: 0), to: Point(x: 1, y: 1))))

        #expect(!PlannerRoundPolicy.pointsAtEarlierScreen(.typeText(text: "a", into: nil)))
        #expect(!PlannerRoundPolicy.pointsAtEarlierScreen(.typeText(text: "a", into: .focused)))
        #expect(!PlannerRoundPolicy.pointsAtEarlierScreen(.press(try KeyCombo(key: "n", modifiers: [.command]))))
        #expect(!PlannerRoundPolicy.pointsAtEarlierScreen(.openURL(URL(string: "https://example.com")!)))
        #expect(!PlannerRoundPolicy.pointsAtEarlierScreen(.openApplication(name: "TextEdit")))
        #expect(!PlannerRoundPolicy.pointsAtEarlierScreen(.wait(milliseconds: 100)))
    }

    @Test("Only a long text counts as the text the request asked for")
    func longText() {
        let long = String(repeating: "a", count: PlannerRoundPolicy.longTextMinimumCharacters)
        let short = String(repeating: "a", count: PlannerRoundPolicy.longTextMinimumCharacters - 1)
        #expect(PlannerRoundPolicy.writesLongText(.typeText(text: long, into: nil)))
        #expect(PlannerRoundPolicy.writesLongText(.setValue(ElementID(rawValue: "e1"), value: long)))
        #expect(!PlannerRoundPolicy.writesLongText(.typeText(text: short, into: nil)))
        #expect(!PlannerRoundPolicy.writesLongText(.press(try! KeyCombo(key: "return", modifiers: []))))
    }

    @Test("Messages in Portuguese and English")
    func messages() {
        #expect(PlannerRoundPolicy.failedAfterWritingMessage(preferredLanguages: ["pt-PT"]) == "Escrevi o texto, mas o passo seguinte falhou.")
        #expect(PlannerRoundPolicy.failedAfterWritingMessage(preferredLanguages: ["pt-BR"]) == "Escrevi o texto, mas o passo seguinte não deu certo.")
        #expect(PlannerRoundPolicy.failedAfterWritingMessage(preferredLanguages: ["en-US"]) == "I wrote the text, but the step after it did not work.")
        #expect(PlannerRoundPolicy.unreadableAfterStepsMessage(preferredLanguages: ["pt-BR"]).hasPrefix("Fiz uma parte"))
    }

    @Test("5.0: after the long text, the failed step is told as such, never as 'try again'", arguments: [
        (InterfaceLanguage.portuguese, "en-US", "Escrevi o texto, mas o passo seguinte falhou.", "I wrote the text, but the step after it did not work."),
        (.english, "pt-PT", "I wrote the text, but the next step failed.", "Escrevi o texto, mas o passo seguinte falhou."),
        (.spanish, "pt-BR", "He escrito el texto, pero el paso siguiente ha fallado.", "Escrevi o texto, mas o passo seguinte não deu certo."),
        (.french, "en-US", "J’ai saisi le texte, mais l’étape suivante a échoué.", "I wrote the text, but the step after it did not work."),
        (.german, "en-US", "Der Text wurde eingegeben, aber der nächste Schritt ist fehlgeschlagen.", "I wrote the text, but the step after it did not work."),
        (.japanese, "en-US", "テキストは入力しましたが、その次の手順に失敗しました。", "I wrote the text, but the step after it did not work."),
        (.chinese, "en-US", "文本已输入，但下一步失败了。", "I wrote the text, but the step after it did not work.")
    ])
    func failedAfterLongTextIsTold(language: InterfaceLanguage, speechLocale: String,
                                  displayMessage: String, speechMessage: String) async {
        let text = TimedPlannerModel.text(400, seed: "Texto longo. ")
        let model = TimedPlannerModel(
            rounds: [["type \(Action.quotedForTest(text))", "click 640,400"], ["click 640,400"], ["done"]],
            failingVerbs: ["click"]
        )
        let run = await model.run("escreve um texto longo", speechLocale: speechLocale, currentDisplayLanguage: { language })
        #expect(run.typedTexts == [text])
        #if os(Windows)
        #expect(run.shownErrors == [displayMessage])
        #expect(run.spokenTexts.filter { $0 == speechMessage }.count == 1)
        #else
        let legacy = PlannerRoundPolicy.failedAfterWritingMessage(preferredLanguages: Locale.preferredLanguages)
        #expect(run.shownErrors == [legacy])
        #expect(run.spokenTexts.filter { $0 == legacy }.count == 1)
        #endif
        #expect(model.account.calls == 2)
    }

    @Test("A short text keeps the replan after a failed step")
    func shortTextKeepsReplan() async {
        let model = TimedPlannerModel(
            rounds: [["type \"receita de pão\"", "click 640,400"], ["click 640,400"], ["press return", "done"]],
            failingVerbs: ["click"]
        )
        let run = await model.run("pesquisa receita de pão")
        #expect(run.executedVerbs == ["type", "click", "press"])
        #expect(run.shownErrors.isEmpty)
        #expect(model.account.calls == 3)
    }

    @Test("Unreadable lines after steps are told, without another answer")
    func unreadableAfterSteps() async {
        let model = TimedPlannerModel(rounds: [["press cmd+n"], ["Claro, aqui está:"], ["done"]])
        let run = await model.run("cria um documento novo")
        #expect(run.executedVerbs == ["press"])
        #expect(run.shownErrors == [PlannerRoundPolicy.unreadableAfterStepsMessage()])
        #expect(model.account.calls == 2)
    }
}
