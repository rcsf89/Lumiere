import Foundation
import Testing
import LumiereCore
import LumiereRuntime

@Suite("Fixed scenario plan previews")
struct TrainingScenarioTests {
    @Test("All scenarios provide a distinct three-step hypothetical preview, with no executable result")
    func scenariosAreDistinct() throws {
        let text = try TrainingPlanPreview.make(.text)
        let navigation = try TrainingPlanPreview.make(.navigation)
        let sensitive = try TrainingPlanPreview.make(.sensitive)
        for plan in [text, navigation, sensitive] {
            #expect(plan.rows.count == 3)
            #expect(plan.localText.contains(plan.scenario.title))
            #expect(plan.localText.contains("SIMULAÇÃO"))
            #expect(plan.localText.contains("Ações executadas: 0"))
            #expect(plan.localText.contains("não são permissões reais"))
            #expect(plan.localText.contains("Nenhum passo pode ser confirmado"))
            for payload in ["training.synthetic.editor", "example-field", "example-button",
                            "Exemplo fictício", "Marcador fictício", "https://example.invalid/"] {
                #expect(!plan.localText.contains(payload))
            }
        }
        #expect(text.rows.map(\.label) != navigation.rows.map(\.label))
        #expect(navigation.rows.map(\.label) != sensitive.rows.map(\.label))
        #expect(text.localText.contains("campo de escrita"))
        #expect(navigation.localText.contains("endereço reservado"))
        #expect(navigation.localText.contains("não feita neste treino"))
    }

    @Test("Windows preview presentation localizes seven languages without changing actions, decisions or CLI output")
    func sevenDisplayLanguages() throws {
        for scenario in TrainingScenario.allCases {
            let plan = try TrainingPlanPreview.make(scenario)
            let legacy = plan.localText
            let rows = plan.rows
            let titles = Set(InterfaceLanguage.allCases.map { plan.localizedText(language: $0) })
            #expect(titles.count == 7)
            for language in InterfaceLanguage.allCases {
                let text = plan.localizedText(language: language)
                let zero = InterfaceText.localized("Ações executadas: 0", language: language)
                #expect(text.contains(zero))
                #expect(text.contains(InterfaceText.localized(scenario.title, language: language)))
                #expect(text.contains(InterfaceText.localized("Nenhum passo pode ser confirmado ou lançado a partir desta pré-visualização.", language: language)))
                #expect(!text.contains("training.synthetic.editor") && !text.contains("example-field"))
            }
            #expect(plan.localText == legacy)
            #expect(plan.rows == rows)
            #expect(plan.localizedText(language: .portuguese) == legacy)
        }
        let sensitive = try TrainingPlanPreview.make(.sensitive)
        let examples: [(InterfaceLanguage, String)] = [(.english, "protected field"), (.spanish, "campo protegido"),
            (.french, "champ protégé"), (.german, "geschütztes Feld"), (.japanese, "保護された入力欄"),
            (.chinese, "受保护的输入框")]
        for (language, sample) in examples {
            #expect(sensitive.localizedText(language: language).contains(sample))
        }
        #expect(sensitive.rows.allSatisfy { $0.verdict == .block && $0.risk == .blocked })
    }

    @Test("Sensitive examples exercise actual absolute Core blocks, not assumed approvals")
    func sensitiveBlocks() throws {
        let plan = try TrainingPlanPreview.make(.sensitive)
        #expect(plan.rows.map(\.verdict) == [.block, .block, .block])
        #expect(plan.rows.allSatisfy { $0.risk == .blocked })
        #expect(plan.rows[0].reasons.contains(.secureField))
        #expect(plan.rows[1].reasons.contains(.selfApproval))
        #expect(plan.rows[2].reasons.contains(.permissionDialog))
        #expect(plan.localText.contains("campo protegido"))
        #expect(plan.localText.contains("não pode aprovar a própria confirmação"))
        #expect(plan.localText.contains("exige intervenção humana"))
        #expect(plan.localText.contains("demonstrações independentes"))
    }

    @Test("Only allowlisted scenario names may be selected; file/live modes cannot be combined")
    func scenarioOptions() throws {
        for scenario in TrainingScenario.allCases {
            let options = try TrainingOptions.parse(["--scenario", scenario.rawValue])
            #expect(options.scenario == scenario)
            #expect(options.actionsFile == nil)
            let legacy = try TrainingOptions.parse(["ignored task", "--dry-run", "--scenario", scenario.rawValue],
                                                   legacyDryRun: true)
            #expect(legacy.scenario == scenario)
        }
        for flags in [
            ["--scenario"],
            ["--scenario", "custom prompt"],
            ["--scenario", "text", "--scenario", "sensitive"],
            ["--scenario", "text", "--actions-file", "C:\\Test\\test.txt"],
            ["--actions-file", "C:\\Test\\test.txt", "--scenario", "navigation"],
            ["--scenario", "text", "--model", "external-model"],
            ["--scenario", "navigation", "--runtime"],
            ["--scenario", "sensitive", "--overlay"]
        ] {
            #expect(throws: TrainingError.self) { try TrainingOptions.parse(flags) }
            #expect(throws: TrainingError.self) { try TrainingOptions.parse(["ignored", "--dry-run"] + flags, legacyDryRun: true) }
        }
        // A misplaced training flag on a real run must not become a live request.
        #expect(throws: TrainingError.self) {
            try TrainingOptions.parse(["real task", "--scenario", "text"], legacyDryRun: true)
        }
    }
}
