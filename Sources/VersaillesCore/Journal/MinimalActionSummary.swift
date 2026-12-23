/// An aggregate for local display, not a replay log. It never keeps action arguments,
/// destinations, identifiers, times, transcripts, error descriptions or screen data.
public enum ActionSummaryKind: String, CaseIterable, Hashable, Sendable {
    case pointer, scroll, keyboard, text, navigation, control, wait

    public init(action: Action) {
        switch action {
        case .click, .moveMouse, .drag: self = .pointer
        case .scroll: self = .scroll
        case .press: self = .keyboard
        case .typeText, .setValue: self = .text
        case .openApplication, .openURL, .activate: self = .navigation
        case .performElementAction: self = .control
        case .wait: self = .wait
        }
    }

    public var label: String {
        switch self {
        case .pointer: return "Ponteiro"
        case .scroll: return "Deslocação"
        case .keyboard: return "Teclado"
        case .text: return "Escrita"
        case .navigation: return "Navegação"
        case .control: return "Controlo"
        case .wait: return "Espera"
        }
    }
}

public struct MinimalActionSummary: Sendable {
    public enum Result: String, CaseIterable, Hashable, Sendable {
        case reportedSuccess, reportedFailure, skippedOrRefused, interrupted, dispatchReturned

        public init(outcome: ActionOutcome) {
            switch outcome {
            case .success: self = .reportedSuccess
            case .failed: self = .reportedFailure
            case .skipped: self = .skippedOrRefused
            case .cancelled: self = .interrupted
            }
        }

        public var label: String {
            switch self {
            case .reportedSuccess: return "Êxito indicado pelo executor"
            case .reportedFailure: return "Falhas"
            case .skippedOrRefused: return "Recusas ou omissões"
            case .interrupted: return "Interrupções"
            case .dispatchReturned: return "Envios que regressaram sem erro (resultado externo não verificado)"
            }
        }
    }

    private var kinds: [ActionSummaryKind: UInt64] = [:]
    private var results: [Result: UInt64] = [:]
    public private(set) var reportedEffects: UInt64 = 0
    public private(set) var unverifiedEffects: UInt64 = 0

    public init() {}

    /// Nil means the caller does not know whether an effect occurred. Never infer an effect from success.
    public mutating func record(action: Action, result: Result, effectApplied: Bool?) {
        let kind = ActionSummaryKind(action: action)
        Self.increment(&kinds[kind, default: 0])
        Self.increment(&results[result, default: 0])
        if effectApplied == true { Self.increment(&reportedEffects) }
        if effectApplied == nil { Self.increment(&unverifiedEffects) }
    }

    private static func increment(_ count: inout UInt64) {
        if count < UInt64.max { count += 1 }
    }

    public func count(_ kind: ActionSummaryKind) -> UInt64 { kinds[kind, default: 0] }
    public func count(_ result: Result) -> UInt64 { results[result, default: 0] }

    public var localText: String {
        let categoryLines = ActionSummaryKind.allCases.map { "\($0.label): \(count($0))" }
        let resultLines = Result.allCases.map { "\($0.label): \(count($0))" }
        return (["Resumo local (contagens, não uma confirmação de conclusão)"]
            + categoryLines + resultLines
            + ["Efeitos indicados pelo executor: \(reportedEffects)",
               "Efeitos desconhecidos: \(unverifiedEffects)"]).joined(separator: "\n")
    }
}
