import Foundation
import Testing
import LumiereCore
import LumiereProviders
import LumiereRuntime

/// Modal-aware pruning in the planner prompt: an open sheet/dialog claims the
/// element budget before the inert window behind it.
@Suite("PlannerPromptBuilder modal pruning")
struct PlannerModalPruningTests {
    private func element(
        _ id: String, _ role: ElementRole, rawRole: String, label: String? = nil,
        parent: String? = nil, depth: Int = 2, y: Double = 20
    ) -> ScreenElement {
        ScreenElement(
            id: ElementID(rawValue: id), role: role, rawRole: rawRole, label: label,
            frame: Rect(x: 10, y: y, width: 200, height: 20),
            parent: parent.map { ElementID(rawValue: $0) }, depth: depth)
    }

    private func prompt(_ elements: [ScreenElement], saying say: String = "faz isso", budget: Int = 1_200) -> String {
        let request = PlannerPromptBuilder(configuration: PlannerPromptConfiguration(snapshotTokenBudget: budget))
            .makeRequest(transcript: PlannerTestFixtures.transcript(say),
                         snapshot: PlannerTestFixtures.snapshot(elements: elements))
        return request.messages[1].content.compactMap { if case let .text(text) = $0 { text } else { nil } }.joined()
    }

    private func line(_ id: String, in prompt: String) -> String? {
        prompt.split(separator: "\n").map(String.init).first { $0.hasPrefix("@\(id) ") }
    }

    /// A long background list, then a sheet at the end of the tree.
    private func backgroundThenSheet(rows: Int = 200) -> [ScreenElement] {
        var elements = [element("win", .window, rawRole: "AXWindow", label: "Janela", depth: 0)]
        elements += (1...rows).map { index in
            element("r\(index)", .row, rawRole: "AXRow", label: "Registro número \(index)",
                    parent: "win", depth: 2, y: Double(index * 22))
        }
        elements.append(element("sheet", .group, rawRole: "AXSheet", label: "Apagar registo?",
                                parent: "win", depth: 1, y: 300))
        elements.append(element("ok", .button, rawRole: "AXButton", label: "Apagar",
                                parent: "sheet", depth: 2, y: 340))
        elements.append(element("cancel", .button, rawRole: "AXButton", label: "Cancelar",
                                parent: "sheet", depth: 2, y: 370))
        return elements
    }

    @Test func dialogButtonsClaimATightBudgetBeforeTheBackgroundList() {
        let user = prompt(backgroundThenSheet(), budget: 120)
        #expect(line("ok", in: user) != nil)
        #expect(line("cancel", in: user) != nil)
        #expect(user.contains("modal @sheet background-inert 200"))
    }

    @Test func backgroundLinesAreLabelledInertAndDialogLinesAreNot() {
        let user = prompt(backgroundThenSheet(rows: 3))
        #expect(line("r1", in: user)?.contains("inert") == true)
        #expect(line("ok", in: user)?.contains("inert") == false)
        #expect(line("sheet", in: user)?.contains("inert") == false)
    }

    @Test func namingABackgroundRowDoesNotJumpItAheadOfTheDialog() {
        let user = prompt(backgroundThenSheet(), saying: "abre o registro 187", budget: 120)
        #expect(line("ok", in: user) != nil)
        #expect(line("cancel", in: user) != nil)
    }

    @Test func noModalNoInertMarking() {
        let user = prompt([
            element("win", .window, rawRole: "AXWindow", label: "Janela", depth: 0),
            element("send", .button, rawRole: "AXButton", label: "Enviar", parent: "win"),
        ])
        #expect(!user.contains("background-inert"))
        #expect(line("send", in: user)?.contains("inert") == false)
    }
}
