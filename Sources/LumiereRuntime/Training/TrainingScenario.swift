import Foundation
import LumiereCore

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

    private static func reasonText(_ reason: SafetyReason) -> String? {
        switch reason {
        case .secureField: return "campo protegido"
        case .selfApproval: return "a aplicação não pode aprovar a própria confirmação"
        case .permissionDialog: return "permissão do sistema exige intervenção humana"
        default: return nil
        }
    }

    /// The CLI/legacy text remains deterministic and does not read a UI preference.
    public var localText: String { render(language: nil) }

    /// The GUI chooses a language only at the presentation boundary. Fixture actions, targets,
    /// identifiers, request grammar and the gate evaluation remain identical for all locales.
    public func localizedText(language: InterfaceLanguage = .current()) -> String {
        render(language: language)
    }

    private func render(language: InterfaceLanguage?) -> String {
        // Only sources authored above may reach this lookup, never an actual action or user text.
        func display(_ source: String) -> String {
            guard let language else { return source }
            return InterfaceText.localized(source, language: language)
        }
        let words = TrainingWords.forLanguage(language ?? .portuguese)
        var lines = [display("MODO DE TREINO — SIMULAÇÃO. PRÉ-VISUALIZAÇÃO FICTÍCIA. Nada será executado."),
                     display(scenario.title), display(scenario.scopeNote), "",
                     display("Avaliações hipotéticas antes de qualquer ação (não são permissões reais):")]
        for row in rows {
            lines.append(display(row.label))
            let risk: String
            switch row.risk {
            case .none: risk = display("sem risco identificado")
            case .low: risk = words.low
            case .medium: risk = words.medium
            case .high: risk = words.high
            case .blocked: risk = words.blocked
            }
            let verdict = display(Self.verdictText(row.verdict))
            let reasons = row.reasons.compactMap { reason -> String? in
                if reason == .secureField { return words.secure }
                return Self.reasonText(reason).map(display)
            }
            let eastAsian = language == .chinese || language == .japanese
            let period = eastAsian ? "。" : "."
            if eastAsian {
                lines.append("   " + verdict + "；" + words.risk + "：" + risk + period)
            } else {
                lines.append("   " + verdict + "; " + words.risk + " " + risk + period)
            }
            if !reasons.isEmpty {
                lines.append("   " + words.rule + reasons.joined(separator: eastAsian ? "；" : "; ") + period)
            }
        }
        lines += ["", display("Ações executadas: 0"), words.zeroCalls,
                  display("Nenhum passo pode ser confirmado ou lançado a partir desta pré-visualização.")]
        return lines.joined(separator: "\n")
    }

    /// These eight visible labels are absent from the source catalog or are intentionally kept
    /// unchanged there as recognition tokens. Keep this occurrence-specific vocabulary separate.
    private struct TrainingWords {
        let risk, rule, low, medium, high, blocked, secure, zeroCalls: String

        static func forLanguage(_ language: InterfaceLanguage) -> Self {
            switch language {
            case .portuguese:
                Self(risk: "risco", rule: "Regra: ", low: "baixo", medium: "médio",
                     high: "elevado", blocked: "bloqueado", secure: "campo protegido", zeroCalls: "Chamadas a modelos ou entrada real: 0")
            case .english:
                Self(risk: "risk", rule: "Rule: ", low: "low", medium: "medium",
                     high: "high", blocked: "blocked", secure: "protected field", zeroCalls: "Model calls or real input: 0")
            case .spanish:
                Self(risk: "riesgo", rule: "Regla: ", low: "bajo", medium: "medio",
                     high: "alto", blocked: "bloqueado", secure: "campo protegido", zeroCalls: "Llamadas a modelos o entradas reales: 0")
            case .french:
                Self(risk: "risque", rule: "Règle : ", low: "faible", medium: "moyen",
                     high: "élevé", blocked: "bloqué", secure: "champ protégé", zeroCalls: "Appels à des modèles ou saisies réelles : 0")
            case .german:
                Self(risk: "Risiko", rule: "Regel: ", low: "niedrig", medium: "mittel",
                     high: "hoch", blocked: "blockiert", secure: "geschütztes Feld", zeroCalls: "Modellaufrufe oder tatsächliche Eingaben: 0")
            case .japanese:
                Self(risk: "リスク", rule: "ルール：", low: "低", medium: "中",
                     high: "高", blocked: "ブロック対象", secure: "保護された入力欄", zeroCalls: "モデル呼び出しや実際の入力：0")
            case .chinese:
                Self(risk: "风险", rule: "规则：", low: "低", medium: "中",
                     high: "高", blocked: "已阻止", secure: "受保护的输入框", zeroCalls: "模型调用或实际输入：0")
            }
        }
    }
}
