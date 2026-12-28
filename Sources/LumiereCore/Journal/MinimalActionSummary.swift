// Only the Windows interface has a language selector. Other platforms retain the
// existing PT-PT output for these local accounting labels.
private var localSummaryLanguage: InterfaceLanguage {
    #if os(Windows)
    .current()
    #else
    .portuguese
    #endif
}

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

    public var label: String { label(in: localSummaryLanguage) }

    public func label(in language: InterfaceLanguage) -> String {
        switch self {
        case .pointer: return InterfaceText.localized("Ponteiro", language: language)
        case .scroll: return InterfaceText.localized("Deslocação", language: language)
        case .keyboard: return InterfaceText.localized("Teclado", language: language)
        case .text: return InterfaceText.localized("Escrita", language: language)
        case .navigation: return InterfaceText.localized("Navegação", language: language)
        case .control: return InterfaceText.localized("Controlo", language: language)
        case .wait: return InterfaceText.localized("Espera", language: language)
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

        public var label: String { label(in: localSummaryLanguage) }

        public func label(in language: InterfaceLanguage) -> String {
            switch self {
            case .reportedSuccess: return InterfaceText.localized("Êxito indicado pelo executor", language: language)
            case .reportedFailure: return InterfaceText.localized("Falhas", language: language)
            case .skippedOrRefused: return InterfaceText.localized("Recusas ou omissões", language: language)
            case .interrupted: return InterfaceText.localized("Interrupções", language: language)
            case .dispatchReturned: return InterfaceText.localized("Envios que regressaram sem erro (resultado externo não verificado)", language: language)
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

    public var localText: String { localText(in: localSummaryLanguage) }

    public func localText(in language: InterfaceLanguage) -> String {
        let categoryLines = ActionSummaryKind.allCases.map { "\($0.label(in: language)): \(count($0))" }
        let resultLines = Result.allCases.map { "\($0.label(in: language)): \(count($0))" }
        return ([InterfaceText.localized("Resumo local (contagens, não uma confirmação de conclusão)", language: language)]
            + categoryLines + resultLines
            + [InterfaceText.formatted(#"Efeitos indicados pelo executor: \(reportedEffects)"#, arguments: [#"\(reportedEffects)"#: String(reportedEffects)], language: language),
               InterfaceText.formatted(#"Efeitos desconhecidos: \(unverifiedEffects)"#, arguments: [#"\(unverifiedEffects)"#: String(unverifiedEffects)], language: language)]).joined(separator: "\n")
    }
}
