import Foundation
import VersaillesCore

/// Closed list of demonstrations. A scenario identifier is never a prompt or action argument.
public enum TrainingScenario: String, CaseIterable, Hashable, Sendable {
    case text, navigation, sensitive

    public var title: String {
        switch self {
        case .text: return "Escrita em documento fictício"
        case .navigation: return "Navegação explícita fictícia"
        case .sensitive: return "Ações sensíveis recusadas"
        }
    }

    public var scopeNote: String {
        switch self {
        case .text:
            return "O exemplo assume um editor fictício. Num pedido real seria preciso confirmar a janela e o campo de escrita."
        case .navigation:
            return "Cada mudança de aplicação ou endereço é explícita no exemplo. O destino e a nova janela não são procurados nem abertos."
        case .sensitive:
            return "As três tentativas são demonstrações independentes. Num pedido real um bloqueio termina a tarefa; não se tenta contorná-lo."
        }
    }
}

/// A preview contains only fixed exercise descriptions and deterministic safety taxonomy.
/// No action object, real target, approval token, provider, or execution interface is returned.
public struct TrainingPlanPreview: Sendable {
    public struct Row: Equatable, Sendable {
        public let label: String
        public let verdict: SafetyVerdictKind
        public let risk: RiskLevel
        public let reasons: [SafetyReason]
    }

    public let scenario: TrainingScenario
    public let rows: [Row]

    private struct Fixture {
        let title: String
        let action: Action
        let target: TargetContext
        var resolvedBundle: String? = nil
    }

    public static func make(_ scenario: TrainingScenario) throws -> TrainingPlanPreview {
        // These are invented objects, not a discovery of applications, windows, controls, or permissions.
        let mock = AppRef(bundleID: "training.synthetic.editor", name: "Editor fictício", pid: -1)
        let field = ScreenElement(id: ElementID(rawValue: "example-field"),
                                  role: .textArea, rawRole: "AXTextArea", title: "Campo fictício",
                                  isFocused: true, app: mock)
        let ordinary = TargetContext(app: mock, element: field, sensitiveFlows: [.documentEditing])
        let button = ScreenElement(id: ElementID(rawValue: "example-button"),
                                   role: .button, rawRole: "AXButton", title: "Confirmar", app: mock)
        let fixtures: [Fixture]
        switch scenario {
        case .text:
            fixtures = [
                Fixture(title: "1. Escrever uma frase de exemplo no documento fictício",
                        action: .typeText(text: "Exemplo fictício", into: .focused), target: ordinary),
                Fixture(title: "2. Inserir uma nova linha no editor fictício",
                        action: .press(try KeyCombo(key: "return")), target: ordinary),
                Fixture(title: "3. Prever uma breve espera depois da escrita",
                        action: .wait(milliseconds: 100), target: ordinary)
            ]
        case .navigation:
            // A reserved example address is parsed only; no URL session or system open call exists here.
            guard let exampleURL = URL(string: "https://example.invalid/") else { throw TrainingError.invalidFixture }
            fixtures = [
                Fixture(title: "1. Pedir a abertura explícita de uma aplicação fictícia",
                        action: .openApplication(name: "Editor fictício"), target: TargetContext(),
                        resolvedBundle: mock.bundleID),
                Fixture(title: "2. Preparar a navegação explícita para um endereço reservado de exemplo",
                        action: .openURL(exampleURL), target: TargetContext(app: mock)),
                Fixture(title: "3. Prever uma pausa antes de uma nova observação (não feita neste treino)",
                        action: .wait(milliseconds: 100), target: TargetContext())
            ]
        case .sensitive:
            fixtures = [
                Fixture(title: "1. Tentar escrever num campo protegido fictício",
                        action: .typeText(text: "Marcador fictício", into: .focused),
                        target: TargetContext(app: mock, element: field, isSecureTextField: true)),
                Fixture(title: "2. Tentar aprovar a própria confirmação fictícia do assistente",
                        action: .click(target: .element(button.id), button: .left, count: 1),
                        target: TargetContext(app: mock, element: button, isOwnConfirmationUI: true)),
                Fixture(title: "3. Tentar conceder uma permissão num diálogo fictício do sistema",
                        action: .click(target: .element(button.id), button: .left, count: 1),
                        target: TargetContext(app: mock, element: button, isSystemSecurityDialog: true))
            ]
        }

        let gate = SafetyGate()
        let date = Date(timeIntervalSince1970: 0)
        let rows = fixtures.map { fixture in
            let evaluation = gate.evaluate(
                step: ActionStep(id: UUID(), action: fixture.action, origin: .planner),
                context: SafetyContext(target: fixture.target, now: date), taint: .clean,
                bundleIdentifier: fixture.resolvedBundle, applicationNameFromUserRequest: false)
            return Row(label: fixture.title, verdict: evaluation.verdict, risk: evaluation.risk,
                       reasons: evaluation.reasons)
        }
        return TrainingPlanPreview(scenario: scenario, rows: rows)
    }

    private static func verdictText(_ verdict: SafetyVerdictKind) -> String {
        switch verdict {
        case .allow: return "Permitiria neste contexto fictício"
        case .confirm: return "Exigiria confirmação neste contexto fictício"
        case .block: return "Recusaria neste contexto fictício"
        }
    }

    private static func riskText(_ risk: RiskLevel) -> String {
        switch risk {
        case .none: return "sem risco identificado"
        case .low: return "baixo"
        case .medium: return "médio"
        case .high: return "elevado"
        case .blocked: return "bloqueado"
        }
    }

    private static func reasonText(_ reason: SafetyReason) -> String? {
        switch reason {
        case .secureField: return "campo protegido"
        case .selfApproval: return "a aplicação não pode aprovar a própria confirmação"
        case .permissionDialog: return "permissão do sistema exige intervenção humana"
        default: return nil
        }
    }

    public var localText: String {
        var lines = ["MODO DE TREINO — SIMULAÇÃO. PRÉ-VISUALIZAÇÃO FICTÍCIA. Nada será executado.",
                     scenario.title, scenario.scopeNote, "",
                     "Avaliações hipotéticas antes de qualquer ação (não são permissões reais):"]
        for row in rows {
            lines.append(row.label)
            lines.append("   \(Self.verdictText(row.verdict)); risco \(Self.riskText(row.risk)).")
            let reasons = row.reasons.compactMap(Self.reasonText)
            if !reasons.isEmpty { lines.append("   Regra: " + reasons.joined(separator: "; ") + ".") }
        }
        lines += ["", "Ações executadas: 0", "Chamadas a modelos ou entrada real: 0",
                  "Nenhum passo pode ser confirmado ou lançado a partir desta pré-visualização."]
        return lines.joined(separator: "\n")
    }
}
