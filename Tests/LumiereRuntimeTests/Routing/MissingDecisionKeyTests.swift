import Foundation
import Testing
import LumiereCore
import LumiereProviders
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("No decision key")
struct MissingDecisionKeyTests {
    private let pt = ["pt-BR"], en = ["en-US"]

    @Test func theMessageAsksForTheDecisionKeyAndNeverForATextModel() {
        let portuguese = SpokenMessages.decisionUnavailable(.notConfigured, preferredLanguages: pt)
        #expect(portuguese.contains("chave de decisão") && portuguese.contains("Jev") && portuguese.contains("Gemini"))
        #expect(!portuguese.contains("ChatGPT"))
        let english = SpokenMessages.decisionUnavailable(.notConfigured, preferredLanguages: en)
        #expect(english.contains("decision key") && !english.contains("ChatGPT"))
    }

    @Test func afterTheFirstStepWhatIsMissingIsSaidInTheRightOrder() {
        let opened = Action.openApplication(name: "Notas")
        let key = SpokenMessages.restNeedsTextModel(firstStep: opened, remainder: "escreve oi",
                                                    missingDecision: .notConfigured, preferredLanguages: pt)
        #expect(key == "Abri o Notas. " + SpokenMessages.needsDecisionKey(preferredLanguages: pt))
        let local = SpokenMessages.restNeedsTextModel(firstStep: opened, remainder: nil,
                                                      missingDecision: .localMode, preferredLanguages: en)
        #expect(local == "I opened Notas. " + SpokenMessages.localModeOnly(preferredLanguages: en))
        // With a decision model, the text model is what is missing.
        #expect(SpokenMessages.restNeedsTextModel(firstStep: opened, remainder: nil, preferredLanguages: pt)
            .contains("conecte um modelo de texto"))
    }

    @Test func theRouterSaysWhyThereIsNoDecision() async throws {
        for (reason, message) in [(SpokenMessages.DecisionProblem.notConfigured, SpokenMessages.needsDecisionKey()),
                                  (.localMode, SpokenMessages.localModeOnly())] {
            var engine = TurnRouterEngine(fastPath: FastPathEngine())
            engine.missingDecision = reason
            let now = Date()
            let request = Transcript(id: UUID(), text: "resume esse artigo em três pontos", isFinal: true, locale: "pt-BR",
                                     startedAt: now, updatedAt: now, providerID: "test")
            let decision = try await engine.route(
                transcript: request, snapshot: JevOnlyFixtures.resultsPage(), screenImage: nil, context: RouterSessionContext(sessionOpen: true),
                speculated: nil)
            guard case let .unableToDecide(said, _) = decision else {
                Issue.record("expected no decision, got \(decision)")
                continue
            }
            #expect(said == message)
        }
    }

    @Test(arguments: ["Olá", "Organiza a minha caixa de entrada", "Acha o botão de enviar"])
    func deliberateTextWithNoModelReportsConfigurationWithoutActions(_ text: String) async throws {
        let engine = TurnRouterEngine()
        let now = Date()
        let request = Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-PT",
            startedAt: now, updatedAt: now, providerID: FastPathEngine.typedProviderID)
        let decision = try await engine.route(transcript: request, snapshot: nil, screenImage: nil,
            context: RouterSessionContext(sessionOpen: true), speculated: nil)
        let expected = SpokenMessages.noConfiguredConversationModel(preferredLanguages: ["pt-PT"])
        guard case let .unableToDecide(message, metrics) = decision else {
            Issue.record("Expected a no-model setup reply, not executable steps")
            return
        }
        #expect(message == expected)
        #expect(!metrics.usedPlannerFallback && !metrics.decisionTimedOut)
        let port: any TurnRouter = engine
        let routed = try await port.route(transcript: request, context: RoutingContext(sessionOpen: true))
        guard case let .local(steps, reply) = routed else {
            Issue.record("The no-model reply was dropped by the routing port")
            return
        }
        #expect(steps.isEmpty && reply == expected)
    }

    @Test(arguments: [
        (RequestOrigin.openMicrophone, "Olá"),
        (RequestOrigin.openMicrophone, "Não é contigo, estou a falar com outra pessoa"),
        (RequestOrigin.shortcut, "Organiza a minha caixa de entrada"),
    ])
    func ambientAndVoiceRoutesKeepTheExistingQuietPort(_ origin: RequestOrigin, _ text: String) async throws {
        let port: any TurnRouter = TurnRouterEngine()
        let now = Date()
        let request = Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-PT",
            startedAt: now, updatedAt: now, providerID: "synthetic-voice", origin: origin)
        let result = try await port.route(transcript: request, context: RoutingContext(sessionOpen: false))
        guard case .ignore = result else {
            Issue.record("Voice routing unexpectedly generated a visible or spoken reply")
            return
        }
    }

    @Test func replyReturnsToIdleWithoutVoiceOrInputEffects() async {
        let port: any TurnRouter = TurnRouterEngine()
        let harness = LoopTestHarness(router: FakeTurnRouter(
            routeHandler: { transcript, context in try await port.route(transcript: transcript, context: context) },
            screenless: true),
            configuration: SessionCoordinatorConfiguration(speakReplies: false))
        let now = Date()
        let request = Transcript(id: UUID(), text: "Olá", isFinal: true, locale: "pt-PT",
            startedAt: now, updatedAt: now, providerID: FastPathEngine.typedProviderID)
        await harness.coordinator.runTurn(transcript: request)
        let expected = SpokenMessages.noConfiguredConversationModel(preferredLanguages: ["pt-PT"])
        let shownStates = await harness.overlay.states
        #expect(shownStates.contains { $0.1 == expected })
        #expect(await harness.coordinator.state == .idle)
        #expect(await harness.executor.executedSteps.isEmpty)
        await harness.coordinator.stop()
    }

    @Test func everyProviderWithAKeyHasAPageAndNoOtherDoes() {
        let presets = ProvidersConfiguration.defaults.providers
            + [.openAISpeechToText(), .openAITextToSpeech(), .quebraGalho(), .quebraGalhoAnthropic()]
        for entry in presets {
            let page = ProviderKeyPage.url(for: entry)
            #expect((page != nil) == (entry.secretRef != nil), "\(entry.id.rawValue)")
            #expect(page.map { $0.scheme == "https" } ?? true)
        }
        #expect(ProviderKeyPage.url(for: .chatGPTSubscription()) == nil)
        #expect(ProviderKeyPage.url(for: .openAICompatible(
            id: ProviderID(rawValue: "mine"), displayName: "Mine", baseURL: URL(fileURLWithPath: "/"), model: "m",
            secretRef: SecretRef(name: "provider.mine.apiKey"), priority: 1)) == nil)
    }

    @Test func screenRecordingCanBeLeftOff() {
        #expect(OnboardingFlow.minimumRequiredPermissions == [.accessibility, .inputMonitoring])
        #expect(OnboardingFlow.orderedPermissions.contains(.screenRecording))
    }
}
