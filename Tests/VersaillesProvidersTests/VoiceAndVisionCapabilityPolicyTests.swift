import Foundation
import Testing
@testable import VersaillesProviders
import VersaillesCore

@Test func textSubscriptionNeverImpliesSpeechOrVision() {
    let subscriptions: [ProviderProfileKind] = [
        .openCodeGo,
        .chatGPTSubscription,
        .claudeCodeSubscription
    ]
    let nonTextModalities: [ProviderModality] = [.vision, .speechToText, .textToSpeech]

    for provider in subscriptions {
        let supported = VoiceAndVisionCapabilityPolicy.supportedModalities(for: provider)
        #expect(supported == [.text])

        for modality in nonTextModalities {
            let context = ModalityEvaluationContext(
                provider: provider,
                hasConfiguredTextProvider: true,
                userOptedIn: true,
                endpointValidated: true,
                modelValidated: true,
                locale: "pt-PT"
            )
            let decision = VoiceAndVisionCapabilityPolicy.evaluate(modality, context: context)
            #expect(!decision.isAllowed)
            #expect(decision.denialReason == .textSubscriptionDoesNotIncludeModality)
            #expect(decision.diagnosticPT?.contains("não recorre silenciosamente") == true)
            #expect(decision.diagnosticEN?.contains("will not silently fall back") == true)
        }
    }
}

@Test func configuredTextProviderAloneNeverGrantsSpeechOnTextAPIs() {
    let textAPIs: [ProviderProfileKind] = [
        .openCodeAPI,
        .openRouter,
        .openAICompatible,
        .anthropic,
        .ollamaLocal,
        .lmStudioLocal
    ]

    for provider in textAPIs {
        for modality in [ProviderModality.speechToText, .textToSpeech] {
            let context = ModalityEvaluationContext(
                provider: provider,
                hasConfiguredTextProvider: true,
                userOptedIn: true,
                endpointValidated: true,
                modelValidated: true
            )
            let decision = VoiceAndVisionCapabilityPolicy.evaluate(modality, context: context)
            #expect(!decision.isAllowed)
            #expect(decision.denialReason == .textSubscriptionDoesNotIncludeModality)
            #expect(decision.asError(in: .portuguesePT) != nil)
        }
    }
}

@Test func unvalidatedVoiceIntegrationIsExplicitlyRefused() {
    let context = ModalityEvaluationContext(
        provider: .gemini,
        hasConfiguredTextProvider: true,
        userOptedIn: true,
        endpointValidated: true,
        modelValidated: true
    )

    let stt = VoiceAndVisionCapabilityPolicy.evaluate(.speechToText, context: context)
    let tts = VoiceAndVisionCapabilityPolicy.evaluate(.textToSpeech, context: context)

    #expect(!stt.isAllowed)
    #expect(stt.denialReason == .integrationNotValidated)
    #expect(stt.diagnosticPT?.contains("ainda não está validada") == true)
    #expect(stt.diagnosticEN?.contains("not yet validated") == true)

    #expect(!tts.isAllowed)
    #expect(tts.denialReason == .integrationNotValidated)
}

@Test func visionRequiresExplicitOptInAndValidatedEndpointAndModel() {
    let withoutOptIn = ModalityEvaluationContext(
        provider: .openAICompatible,
        hasConfiguredTextProvider: true,
        userOptedIn: false,
        endpointValidated: true,
        modelValidated: true
    )
    let optInDecision = VoiceAndVisionCapabilityPolicy.evaluate(.vision, context: withoutOptIn)
    #expect(!optInDecision.isAllowed)
    #expect(optInDecision.denialReason == .missingExplicitOptIn)
    #expect(optInDecision.diagnosticPT?.contains("autorização explícita") == true)
    #expect(optInDecision.diagnosticEN?.contains("explicit opt-in") == true)

    let withoutEndpoint = ModalityEvaluationContext(
        provider: .ollamaLocal,
        userOptedIn: true,
        endpointValidated: false,
        modelValidated: true
    )
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.vision, context: withoutEndpoint).denialReason == .missingValidatedEndpoint)

    let withoutModel = ModalityEvaluationContext(
        provider: .lmStudioLocal,
        userOptedIn: true,
        endpointValidated: true,
        modelValidated: false
    )
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.vision, context: withoutModel).denialReason == .missingValidatedModel)

    let fullyValidated = ModalityEvaluationContext(
        provider: .ollamaLocal,
        userOptedIn: true,
        endpointValidated: true,
        modelValidated: true
    )
    let allowed = VoiceAndVisionCapabilityPolicy.evaluate(.vision, context: fullyValidated)
    #expect(allowed.isAllowed)
    #expect(allowed.denialReason == nil)
    #expect(allowed.asError() == nil)
}

@Test func remoteSpeechBYOKRequiresOptInEndpointAndModelAndRefusesTextOrVision() {
    let missingOptIn = ModalityEvaluationContext(
        provider: .openAISpeech,
        userOptedIn: false,
        endpointValidated: true,
        modelValidated: true
    )
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.speechToText, context: missingOptIn).denialReason == .missingExplicitOptIn)
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.textToSpeech, context: missingOptIn).denialReason == .missingExplicitOptIn)

    let validSpeech = ModalityEvaluationContext(
        provider: .openAISpeech,
        userOptedIn: true,
        endpointValidated: true,
        modelValidated: true,
        locale: "pt-PT"
    )
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.speechToText, context: validSpeech).isAllowed)
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.textToSpeech, context: validSpeech).isAllowed)
    #expect(!VoiceAndVisionCapabilityPolicy.evaluate(.text, context: validSpeech).isAllowed)
    #expect(!VoiceAndVisionCapabilityPolicy.evaluate(.vision, context: validSpeech).isAllowed)
}

@Test func localPortugalSpeechEnforcesStrictPtPTWithoutVariantFallback() {
    let validSTT = ModalityEvaluationContext(
        provider: .localOfflinePortugalSTT,
        modelValidated: true,
        locale: "pt-PT"
    )
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.speechToText, context: validSTT).isAllowed)

    let ptBRSTT = ModalityEvaluationContext(
        provider: .localOfflinePortugalSTT,
        modelValidated: true,
        locale: "pt-BR"
    )
    let sttDenied = VoiceAndVisionCapabilityPolicy.evaluate(.speechToText, context: ptBRSTT)
    #expect(!sttDenied.isAllowed)
    #expect(sttDenied.denialReason == .unsupportedLocaleVariant)
    #expect(sttDenied.diagnosticPT?.contains("pt-PT") == true)
    #expect(sttDenied.diagnosticEN?.contains("European Portuguese (pt-PT)") == true)

    let ptBRTTS = ModalityEvaluationContext(
        provider: .windowsLocalPortugalTTS,
        modelValidated: true,
        locale: "pt_BR"
    )
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.textToSpeech, context: ptBRTTS).denialReason == .unsupportedLocaleVariant)

    let unvalidatedModelTTS = ModalityEvaluationContext(
        provider: .windowsLocalPortugalTTS,
        modelValidated: false,
        locale: "pt-PT"
    )
    #expect(VoiceAndVisionCapabilityPolicy.evaluate(.textToSpeech, context: unvalidatedModelTTS).denialReason == .missingValidatedModel)
}

@Test func capabilitySetHelperSeparatesTextFromVisionAndSpeech() {
    let textOnly: Set<Capability> = [.textInput, .textGeneration, .streamingOutput]
    #expect(VoiceAndVisionCapabilityPolicy.capabilities(textOnly, satisfy: .text))
    #expect(!VoiceAndVisionCapabilityPolicy.capabilities(textOnly, satisfy: .vision))
    #expect(!VoiceAndVisionCapabilityPolicy.capabilities(textOnly, satisfy: .speechToText))
    #expect(!VoiceAndVisionCapabilityPolicy.capabilities(textOnly, satisfy: .textToSpeech))

    let withVision: Set<Capability> = [.textGeneration, .imageInput]
    #expect(VoiceAndVisionCapabilityPolicy.capabilities(withVision, satisfy: .vision))
    #expect(!VoiceAndVisionCapabilityPolicy.capabilities(withVision, satisfy: .speechToText))

    let streamingSTT: Set<Capability> = [.streamingSpeechToText]
    #expect(VoiceAndVisionCapabilityPolicy.capabilities(streamingSTT, satisfy: .speechToText))
}

@Test func requireThrowsTypedVersaillesErrorInRequestedLanguage() {
    let context = ModalityEvaluationContext(
        provider: .openCodeGo,
        hasConfiguredTextProvider: true,
        userOptedIn: true,
        endpointValidated: true,
        modelValidated: true
    )

    do {
        try VoiceAndVisionCapabilityPolicy.require(.speechToText, context: context, language: .english)
        Issue.record("Expected require(.speechToText) to throw for OpenCode Go")
    } catch let error as VersaillesError {
        if case let .unsupported(message) = error {
            #expect(message.contains("speech-to-text"))
            #expect(message.contains("will not silently fall back"))
        } else {
            Issue.record("Expected VersaillesError.unsupported, got \(error)")
        }
    } catch {
        Issue.record("Unexpected error type: \(error)")
    }
}
