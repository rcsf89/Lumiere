import Foundation
import VersaillesCore

/// Distinct functional modalities evaluated independently by provider policy.
///
/// Configuring a provider for ``text`` never implies availability of ``vision``,
/// ``speechToText``, or ``textToSpeech``.
public enum ProviderModality: String, CaseIterable, Hashable, Codable, Sendable {
    case text
    case vision
    case speechToText
    case textToSpeech
}

/// Known Lumière provider profiles whose capabilities are evaluated explicitly.
public enum ProviderProfileKind: String, CaseIterable, Hashable, Codable, Sendable {
    /// OpenCode Go subscription plan (text-only; never falls back to API balance).
    case openCodeGo
    /// OpenCode API balance endpoint.
    case openCodeAPI
    /// OpenRouter API endpoint.
    case openRouter
    /// Generic OpenAI-compatible remote text/vision endpoint.
    case openAICompatible
    /// OpenAI-compatible BYOK speech endpoint (`/v1/audio/transcriptions` & `/v1/audio/speech`).
    case openAISpeech
    /// Anthropic Messages API.
    case anthropic
    /// Google Gemini API.
    case gemini
    /// ChatGPT account subscription sign-in (text-only).
    case chatGPTSubscription
    /// Claude Code subscription CLI (text-only).
    case claudeCodeSubscription
    /// Local Ollama loopback server.
    case ollamaLocal
    /// Local LM Studio loopback server.
    case lmStudioLocal
    /// Local offline European Portuguese (pt-PT) speech-to-text engine.
    case localOfflinePortugalSTT
    /// Windows local WinRT/SAPI European Portuguese (pt-PT) text-to-speech engine.
    case windowsLocalPortugalTTS
    /// Opt-in Azure AI Speech Neural TTS (PT-PT, EN-GB, EN-US, ES-ES, FR-FR; Free F0 / BYOK).
    case azureSpeechPortugalTTS
    /// Apple platform speech services.
    case appleSpeech

    /// Whether this provider profile sends requests over a network endpoint.
    public var requiresValidatedEndpoint: Bool {
        switch self {
        case .openCodeGo, .openCodeAPI, .openRouter, .openAICompatible, .openAISpeech,
             .anthropic, .gemini, .ollamaLocal, .lmStudioLocal, .azureSpeechPortugalTTS:
            return true
        case .chatGPTSubscription, .claudeCodeSubscription,
             .localOfflinePortugalSTT, .windowsLocalPortugalTTS, .appleSpeech:
            return false
        }
    }

    /// Whether this provider profile requires an explicit validated model or voice identifier.
    public var requiresValidatedModel: Bool {
        switch self {
        case .openCodeGo, .openCodeAPI, .openRouter, .openAICompatible, .openAISpeech,
             .anthropic, .gemini, .chatGPTSubscription, .claudeCodeSubscription,
             .ollamaLocal, .lmStudioLocal, .localOfflinePortugalSTT, .windowsLocalPortugalTTS,
             .azureSpeechPortugalTTS:
            return true
        case .appleSpeech:
            return false
        }
    }

    /// Whether this provider profile is a text-only subscription plan whose text access
    /// must never be assumed to include voice or vision.
    public var isTextOnlySubscription: Bool {
        switch self {
        case .openCodeGo, .chatGPTSubscription, .claudeCodeSubscription:
            return true
        default:
            return false
        }
    }

    /// Whether this provider strictly requires European Portuguese (`pt-PT`) without variant fallback.
    public var requiresStrictPortugalLocale: Bool {
        switch self {
        case .localOfflinePortugalSTT, .windowsLocalPortugalTTS:
            return true
        default:
            return false
        }
    }

    /// Explicit allowlist of speech locales when a provider restricts supported languages/variants.
    /// `nil` means the provider does not enforce a fixed locale allowlist at the policy layer.
    public var allowedSpeechLocales: Set<String>? {
        switch self {
        case .localOfflinePortugalSTT, .windowsLocalPortugalTTS:
            return ["pt-pt"]
        case .azureSpeechPortugalTTS:
            return ["pt-pt", "en-gb", "en-us", "es-es", "fr-fr"]
        default:
            return nil
        }
    }
}

/// Explicit validation status of a single modality on a provider profile.
public enum ModalitySupport: Hashable, Sendable {
    /// The modality has a validated Lumière integration path on this provider.
    case supported(requiresOptIn: Bool, isRemote: Bool)
    /// The provider may offer this modality externally, but Lumière has no validated integration yet.
    case unvalidated
    /// The provider does not support this modality.
    case unsupported

    public var isSupported: Bool {
        if case .supported = self { return true }
        return false
    }
}

/// Language for safe, user-facing diagnostic explanations.
public enum DiagnosticLanguage: String, CaseIterable, Hashable, Codable, Sendable {
    case portuguesePT = "pt-PT"
    case english = "en"
}

/// Specific policy reason why a modality request was refused.
public enum ModalityDenialReason: String, CaseIterable, Hashable, Codable, Sendable {
    case textSubscriptionDoesNotIncludeModality
    case providerDoesNotSupportModality
    case integrationNotValidated
    case missingExplicitOptIn
    case missingValidatedEndpoint
    case missingValidatedModel
    case unsupportedLocaleVariant
}

/// Inputs required to evaluate whether a modality may be used on a given provider.
public struct ModalityEvaluationContext: Hashable, Sendable {
    public var provider: ProviderProfileKind
    /// Whether the user already has a configured text provider or subscription.
    /// Recorded for diagnostics only; it NEVER grants vision, STT, or TTS permission.
    public var hasConfiguredTextProvider: Bool
    /// Explicit user opt-in for the requested modality (required for vision and remote speech).
    public var userOptedIn: Bool
    /// Whether the provider's endpoint URL passed validation (HTTPS or verified loopback).
    public var endpointValidated: Bool
    /// Whether the specific model or voice identifier was validated for this provider.
    public var modelValidated: Bool
    /// Optional BCP-47 locale requested for speech modalities (e.g. `"pt-PT"`).
    public var locale: String?

    public init(
        provider: ProviderProfileKind,
        hasConfiguredTextProvider: Bool = false,
        userOptedIn: Bool = false,
        endpointValidated: Bool = false,
        modelValidated: Bool = false,
        locale: String? = nil
    ) {
        self.provider = provider
        self.hasConfiguredTextProvider = hasConfiguredTextProvider
        self.userOptedIn = userOptedIn
        self.endpointValidated = endpointValidated
        self.modelValidated = modelValidated
        self.locale = locale
    }
}

/// Result of evaluating a provider and modality against ``VoiceAndVisionCapabilityPolicy``.
public struct ModalityPolicyDecision: Hashable, Sendable {
    public let isAllowed: Bool
    public let provider: ProviderProfileKind
    public let modality: ProviderModality
    public let denialReason: ModalityDenialReason?
    public let diagnosticPT: String?
    public let diagnosticEN: String?

    public init(
        isAllowed: Bool,
        provider: ProviderProfileKind,
        modality: ProviderModality,
        denialReason: ModalityDenialReason? = nil,
        diagnosticPT: String? = nil,
        diagnosticEN: String? = nil
    ) {
        self.isAllowed = isAllowed
        self.provider = provider
        self.modality = modality
        self.denialReason = denialReason
        self.diagnosticPT = diagnosticPT
        self.diagnosticEN = diagnosticEN
    }

    /// Returns the safe diagnostic message in the requested language, or `nil` if allowed.
    public func diagnostic(in language: DiagnosticLanguage) -> String? {
        switch language {
        case .portuguesePT: return diagnosticPT
        case .english: return diagnosticEN
        }
    }

    /// Converts a denied policy decision into a safe ``VersaillesError`` without leaking secrets or URLs.
    public func asError(in language: DiagnosticLanguage = .portuguesePT) -> VersaillesError? {
        guard !isAllowed, let reason = denialReason, let message = diagnostic(in: language) else {
            return nil
        }
        switch reason {
        case .textSubscriptionDoesNotIncludeModality,
             .providerDoesNotSupportModality,
             .integrationNotValidated,
             .unsupportedLocaleVariant:
            return .unsupported(message)
        case .missingExplicitOptIn:
            return .missingCapability(message)
        case .missingValidatedEndpoint, .missingValidatedModel:
            return .providerUnavailable(message)
        }
    }
}

/// Enforces explicit modality separation across text, vision, speech-to-text, and text-to-speech.
///
/// Core invariants:
/// 1. Having a configured text provider or subscription NEVER implies STT, TTS, or vision capability.
/// 2. Vision and remote speech always require explicit user opt-in in addition to provider support.
/// 3. Network-backed and model-backed providers require a validated endpoint and validated model.
/// 4. Unavailability is reported explicitly in PT-PT and EN with zero silent fallback to another
///    provider, API balance, or language variant.
public enum VoiceAndVisionCapabilityPolicy: Sendable {

    /// Explicit capability matrix per provider profile and modality.
    public static func support(
        for modality: ProviderModality,
        on provider: ProviderProfileKind
    ) -> ModalitySupport {
        switch (provider, modality) {
        // Text-only subscriptions: never assume vision, STT, or TTS.
        case (.openCodeGo, .text):
            return .supported(requiresOptIn: false, isRemote: true)
        case (.openCodeGo, .vision):
            return .unvalidated
        case (.openCodeGo, .speechToText), (.openCodeGo, .textToSpeech):
            return .unsupported

        case (.chatGPTSubscription, .text), (.claudeCodeSubscription, .text):
            return .supported(requiresOptIn: false, isRemote: true)
        case (.chatGPTSubscription, .vision), (.claudeCodeSubscription, .vision):
            return .unvalidated
        case (.chatGPTSubscription, .speechToText), (.chatGPTSubscription, .textToSpeech),
             (.claudeCodeSubscription, .speechToText), (.claudeCodeSubscription, .textToSpeech):
            return .unsupported

        // Remote text + opt-in vision APIs (no integrated STT/TTS).
        case (.openCodeAPI, .text), (.openRouter, .text), (.openAICompatible, .text),
             (.anthropic, .text), (.gemini, .text):
            return .supported(requiresOptIn: false, isRemote: true)
        case (.openCodeAPI, .vision), (.openRouter, .vision), (.openAICompatible, .vision),
             (.anthropic, .vision), (.gemini, .vision):
            return .supported(requiresOptIn: true, isRemote: true)
        case (.openCodeAPI, .speechToText), (.openCodeAPI, .textToSpeech),
             (.openRouter, .speechToText), (.openRouter, .textToSpeech),
             (.openAICompatible, .speechToText), (.openAICompatible, .textToSpeech),
             (.anthropic, .speechToText), (.anthropic, .textToSpeech):
            return .unsupported
        case (.gemini, .speechToText), (.gemini, .textToSpeech):
            return .unvalidated

        // Remote OpenAI-compatible speech BYOK (STT/TTS only; explicit opt-in required).
        case (.openAISpeech, .speechToText), (.openAISpeech, .textToSpeech):
            return .supported(requiresOptIn: true, isRemote: true)
        case (.openAISpeech, .text), (.openAISpeech, .vision):
            return .unsupported

        // Local loopback servers: text + explicit opt-in local vision; no STT/TTS.
        case (.ollamaLocal, .text), (.lmStudioLocal, .text):
            return .supported(requiresOptIn: false, isRemote: false)
        case (.ollamaLocal, .vision), (.lmStudioLocal, .vision):
            return .supported(requiresOptIn: true, isRemote: false)
        case (.ollamaLocal, .speechToText), (.ollamaLocal, .textToSpeech),
             (.lmStudioLocal, .speechToText), (.lmStudioLocal, .textToSpeech):
            return .unsupported

        // Local speech engines.
        case (.localOfflinePortugalSTT, .speechToText):
            return .supported(requiresOptIn: false, isRemote: false)
        case (.localOfflinePortugalSTT, .text), (.localOfflinePortugalSTT, .vision), (.localOfflinePortugalSTT, .textToSpeech):
            return .unsupported

        case (.windowsLocalPortugalTTS, .textToSpeech):
            return .supported(requiresOptIn: false, isRemote: false)
        case (.windowsLocalPortugalTTS, .text), (.windowsLocalPortugalTTS, .vision), (.windowsLocalPortugalTTS, .speechToText):
            return .unsupported

        case (.azureSpeechPortugalTTS, .textToSpeech):
            return .supported(requiresOptIn: true, isRemote: true)
        case (.azureSpeechPortugalTTS, .text), (.azureSpeechPortugalTTS, .vision), (.azureSpeechPortugalTTS, .speechToText):
            return .unsupported

        case (.appleSpeech, .speechToText), (.appleSpeech, .textToSpeech):
            return .supported(requiresOptIn: false, isRemote: false)
        case (.appleSpeech, .text), (.appleSpeech, .vision):
            return .unsupported
        }
    }

    /// Returns the set of modalities that have a validated integration on `provider`.
    public static func supportedModalities(for provider: ProviderProfileKind) -> Set<ProviderModality> {
        Set(ProviderModality.allCases.filter { support(for: $0, on: provider).isSupported })
    }

    /// Checks whether a registered provider's advertised ``Capability`` set explicitly covers `modality`.
    /// Having `.textGeneration` never satisfies `.vision`, `.speechToText`, or `.textToSpeech`.
    public static func capabilities(_ capabilities: Set<Capability>, satisfy modality: ProviderModality) -> Bool {
        switch modality {
        case .text:
            return capabilities.contains(.textGeneration)
        case .vision:
            return capabilities.contains(.imageInput)
        case .speechToText:
            return capabilities.contains(.speechToText) || capabilities.contains(.streamingSpeechToText)
        case .textToSpeech:
            return capabilities.contains(.textToSpeech)
        }
    }

    /// Evaluates whether `modality` can be used under `context`.
    public static func evaluate(
        _ modality: ProviderModality,
        context: ModalityEvaluationContext
    ) -> ModalityPolicyDecision {
        let provider = context.provider
        let status = support(for: modality, on: provider)

        switch status {
        case .unsupported:
            let reason: ModalityDenialReason = (modality != .text && (provider.isTextOnlySubscription || context.hasConfiguredTextProvider))
                ? .textSubscriptionDoesNotIncludeModality
                : .providerDoesNotSupportModality
            return denied(provider: provider, modality: modality, reason: reason)

        case .unvalidated:
            let reason: ModalityDenialReason = (modality != .text && provider.isTextOnlySubscription)
                ? .textSubscriptionDoesNotIncludeModality
                : .integrationNotValidated
            return denied(provider: provider, modality: modality, reason: reason)

        case let .supported(requiresOptIn, isRemote):
            if requiresOptIn && !context.userOptedIn {
                return denied(provider: provider, modality: modality, reason: .missingExplicitOptIn, isRemote: isRemote)
            }
            if provider.requiresValidatedEndpoint && !context.endpointValidated {
                return denied(provider: provider, modality: modality, reason: .missingValidatedEndpoint, isRemote: isRemote)
            }
            if provider.requiresValidatedModel && !context.modelValidated {
                return denied(provider: provider, modality: modality, reason: .missingValidatedModel, isRemote: isRemote)
            }
            if (modality == .speechToText || modality == .textToSpeech),
               let allowedLocales = provider.allowedSpeechLocales,
               let locale = context.locale,
               !allowedLocales.contains(normalizeLocale(locale)) {
                return denied(provider: provider, modality: modality, reason: .unsupportedLocaleVariant, isRemote: isRemote)
            }
            return ModalityPolicyDecision(isAllowed: true, provider: provider, modality: modality)
        }
    }

    /// Throws a safe ``VersaillesError`` if `modality` is not permitted under `context`.
    public static func require(
        _ modality: ProviderModality,
        context: ModalityEvaluationContext,
        language: DiagnosticLanguage = .portuguesePT
    ) throws {
        let decision = evaluate(modality, context: context)
        if let error = decision.asError(in: language) {
            throw error
        }
    }

    private static func normalizeLocale(_ locale: String) -> String {
        locale
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
    }

    private static func denied(
        provider: ProviderProfileKind,
        modality: ProviderModality,
        reason: ModalityDenialReason,
        isRemote: Bool = false
    ) -> ModalityPolicyDecision {
        let messages = diagnostics(for: reason, modality: modality, isRemote: isRemote)
        return ModalityPolicyDecision(
            isAllowed: false,
            provider: provider,
            modality: modality,
            denialReason: reason,
            diagnosticPT: messages.pt,
            diagnosticEN: messages.en
        )
    }

    private static func diagnostics(
        for reason: ModalityDenialReason,
        modality: ProviderModality,
        isRemote: Bool
    ) -> (pt: String, en: String) {
        let modalityPT: String
        let modalityEN: String
        switch modality {
        case .text:
            modalityPT = "geração de texto"
            modalityEN = "text generation"
        case .vision:
            modalityPT = "visão (envio de imagens)"
            modalityEN = "vision (image input)"
        case .speechToText:
            modalityPT = "reconhecimento de voz (STT)"
            modalityEN = "speech-to-text (STT)"
        case .textToSpeech:
            modalityPT = "síntese de voz (TTS)"
            modalityEN = "text-to-speech (TTS)"
        }

        switch reason {
        case .textSubscriptionDoesNotIncludeModality:
            return (
                pt: "A subscrição ou fornecedor de texto configurado não inclui \(modalityPT) validado. Configura um fornecedor dedicado para esta modalidade; o Lumière não recorre silenciosamente a outro fornecedor nem a outro saldo.",
                en: "The configured text subscription or provider does not include validated \(modalityEN). Configure a dedicated provider for this modality; Lumiere will not silently fall back to another provider or balance."
            )
        case .providerDoesNotSupportModality:
            return (
                pt: "O fornecedor seleccionado não suporta \(modalityPT). Não foi activada nenhuma alternativa automática.",
                en: "The selected provider does not support \(modalityEN). No automatic fallback was used."
            )
        case .integrationNotValidated:
            return (
                pt: "A integração de \(modalityPT) para este fornecedor ainda não está validada no Lumière. Não foi activada nenhuma alternativa automática.",
                en: "The \(modalityEN) integration for this provider is not yet validated in Lumiere. No automatic fallback was used."
            )
        case .missingExplicitOptIn:
            if isRemote {
                return (
                    pt: "A modalidade de \(modalityPT) remota requer autorização explícita nas definições antes de enviar dados. Nenhuma alternativa foi activada.",
                    en: "Remote \(modalityEN) requires explicit opt-in in settings before sending data. No fallback was used."
                )
            }
            return (
                pt: "A modalidade de \(modalityPT) requer activação explícita nas definições antes de ser utilizada. Nenhuma alternativa foi activada.",
                en: "\(modalityEN.capitalized) requires explicit opt-in in settings before use. No fallback was used."
            )
        case .missingValidatedEndpoint:
            return (
                pt: "O endereço do fornecedor para \(modalityPT) ainda não foi validado. Confirma a ligação nas definições; não há recurso silencioso a outro serviço.",
                en: "The provider endpoint for \(modalityEN) has not been validated. Verify the connection in settings; there is no silent fallback to another service."
            )
        case .missingValidatedModel:
            return (
                pt: "O modelo ou voz para \(modalityPT) ainda não foi validado para este fornecedor. Selecciona um identificador válido nas definições; não há recurso silencioso a outro serviço.",
                en: "The model or voice for \(modalityEN) has not been validated for this provider. Select a valid identifier in settings; there is no silent fallback to another service."
            )
        case .unsupportedLocaleVariant:
            return (
                pt: "Este motor local de \(modalityPT) aceita apenas português de Portugal (pt-PT). O Lumière não substitui silenciosamente por outra variante de idioma nem por um serviço remoto.",
                en: "This local \(modalityEN) engine accepts only European Portuguese (pt-PT). Lumiere will not silently substitute another language variant or a remote service."
            )
        }
    }
}
