import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

/// the field log (build 22:05, 20/12/2026): the same request said again got `done` from the planner on its
/// first round, with nothing done, and the pill closed without a word. Two causes, two rules:
///
/// - Lumiere never closes silently without having done the request (`done` with nothing done is said).
/// - The planner is told what THIS turn already did, never what earlier turns did: its prompt says that the
///   steps of the history are done and must not be repeated, so a repeated request looked done already.
@Suite("Planner done without acting", .serialized)
struct PlannerDoneWithoutActingTests {
    @Test("A planner that answers only done, with nothing done in the turn, is told to the person", arguments: [
        (InterfaceLanguage.portuguese, "en-US", "Não percebi o pedido «Ouais mais c'est bon.». Não fiz nada.", "I didn't understand the request “Ouais mais c'est bon.”. I did nothing."),
        (.english, "pt-PT", "I did not understand the request “Ouais mais c'est bon.”. I did nothing.", "Não percebi o pedido “Ouais mais c'est bon.”. Não fiz nada."),
        (.spanish, "pt-BR", "No he entendido la solicitud «Ouais mais c'est bon.». No he hecho nada.", "Não entendi o pedido “Ouais mais c'est bon.”. Não fiz nada."),
        (.french, "en-US", "Je n’ai pas compris la demande « Ouais mais c'est bon. ». Je n’ai rien fait.", "I didn't understand the request “Ouais mais c'est bon.”. I did nothing."),
        (.german, "en-US", "Ich habe die Anfrage „Ouais mais c'est bon.“ nicht verstanden. Ich habe nichts ausgeführt.", "I didn't understand the request “Ouais mais c'est bon.”. I did nothing."),
        (.japanese, "en-US", "リクエスト「Ouais mais c'est bon.」を理解できませんでした。何も実行していません。", "I didn't understand the request “Ouais mais c'est bon.”. I did nothing."),
        (.chinese, "en-US", "未能理解请求“Ouais mais c'est bon.”。未执行任何操作。", "I didn't understand the request “Ouais mais c'est bon.”. I did nothing.")
    ])
    func doneWithNothingDoneIsNeverSilent(language: InterfaceLanguage, speechLocale: String,
                                          displayMessage: String, speechMessage: String) async {
        let router = FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.control(.done)])) }
        let configuration = SessionCoordinatorConfiguration(interruptedDisplayDuration: .milliseconds(120),
                                                            defaultLocale: speechLocale)
        let harness = LoopTestHarness(router: router, configuration: configuration, currentDisplayLanguage: { language })

        // Heard wrong, in a language nobody spoke.
        let heard = "Ouais mais c'est bon."
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript(heard))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await harness.executor.executedSteps.isEmpty)
        let shown = await harness.overlay.states.filter { $0.0 == .error }.compactMap(\.1)
        #if os(Windows)
        // The caption is local UI text, not the voice's punctuation or locale.
        #expect(shown == [displayMessage])
        #expect(await harness.voice.spokenTexts.contains(speechMessage))
        #else
        // Legacy platforms present the spoken message and keep the system-language rule.
        let legacy = SpokenMessages.requestNotUnderstood(heard: heard, preferredLanguages: Locale.preferredLanguages)
        #expect(shown == [legacy])
        #expect(await harness.voice.spokenTexts.contains(legacy))
        #endif
        await harness.coordinator.stop()
    }

    @Test("What was heard is said in both languages, cut when long")
    func bothLanguages() {
        let pt = SpokenMessages.requestNotUnderstood(heard: "Uma dez segundos.", preferredLanguages: ["pt-BR"])
        let en = SpokenMessages.requestNotUnderstood(heard: "Uma dez segundos.", preferredLanguages: ["en-US"])
        #expect(pt.contains("Não entendi") && pt.contains("Uma dez segundos."))
        #expect(en.contains("didn't understand") && en.contains("Uma dez segundos."))
        #expect(SpokenMessages.requestNotUnderstood(heard: String(repeating: "a", count: 400)).count < 130)
    }

    @Test("done after steps ran says nothing more: the request was served")
    func doneAfterStepsIsQuiet() async {
        let open = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let router = FakeTurnRouter { _, _ in .planner(stream: makePlannedStream([.action(open), .control(.done)])) }
        let harness = LoopTestHarness(router: router)

        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("abre o Notas"))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await harness.executor.executedSteps.map(\.id) == [open.id])
        #expect(await harness.overlay.states.filter { $0.0 == .error }.isEmpty)
        await harness.coordinator.stop()
    }

    @Test("The planner is told what this turn did, never what an earlier turn did")
    func historyIsScopedToTheTurn() async {
        let earlier = LoopTestFixtures.step(.openURL(URL(string: "https://www.example.com/results?q=jazz")!), origin: .fastPath)
        let first = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
        let second = LoopTestFixtures.step(.press(try! KeyCombo(key: "n", modifiers: [.command])), origin: .fastPath)
        let router = FakeTurnRouter(
            routeHandler: { transcript, _ in
                transcript.text == "primeiro pedido"
                    ? .local(steps: [earlier])
                    : .planner(stream: makePlannedStream([.action(first)]))
            },
            continueHandler: { _, context in
                context.iteration == 1 ? makePlannedStream([.action(second), .control(.done)]) : nil
            }
        )
        let harness = LoopTestHarness(router: router)

        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("primeiro pedido"))
        _ = await waitUntil { await harness.coordinator.state == .idle }
        await harness.coordinator.runTurn(transcript: LoopTestFixtures.transcript("segundo pedido"))
        _ = await waitUntil { await harness.coordinator.state == .idle }

        #expect(await harness.executor.executedSteps.map(\.id) == [earlier.id, first.id, second.id])
        let routed = await router.routedContexts
        #expect(routed.count == 2)
        // The second request starts with nothing done: the first one's step is not in its history.
        #expect(routed.last?.history.isEmpty == true, "\(String(describing: routed.last?.history.map(\.stepID)))")
        let continued = await router.continuationContexts
        #expect(continued.last?.history.map(\.stepID) == [first.id])
        // The journal itself keeps everything: only what the planner is shown is scoped.
        #expect(await harness.journal.count() == 3)
        await harness.coordinator.stop()
    }
}
