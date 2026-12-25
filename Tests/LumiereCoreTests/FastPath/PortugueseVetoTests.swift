import Foundation
import Testing
@testable import LumiereCore

@Suite("European Portuguese vetoes and explicit withdrawals")
struct PortugueseVetoTests {
    private func decide(_ text: String, final: Bool = true) -> FastPathDecision {
        let transcript = Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-PT",
                                    startedAt: .distantPast, updatedAt: .distantPast,
                                    providerID: "test-recogniser", origin: .shortcut)
        return FastPathEngine().evaluate(transcript: transcript, sessionOpen: true, snapshot: nil, lastActionLine: nil)
    }

    @Test(arguments: [
        "Lumière, não envies a mensagem", "por favor não lhe envies o documento", "não pagues a fatura",
        "nunca publiques isto", "não apagues o ficheiro", "não carregues no botão", "nem feches o separador",
        "não aceites a confirmação", "não canceles a transferência", "não transfiras o dinheiro",
        "nao facas o pagamento", "não o partilhes", "não guardes a palavra-passe",
        "não envies a mensagem, antes mostra-me o texto",
    ])
    func leadingVetoNeverPlansOrActs(_ words: String) {
        for final in [false, true] {
            let result = decide(words, final: final)
            #expect(result.route == .ignore)
            #expect(!result.stop && result.actions.isEmpty && result.intent == nil && result.remainder == nil)
        }
    }

    @Test(arguments: ["podes parar?", "podes cancelar isso", "Por favor, não faças isto",
                      "não continues", "fica por aqui", "consegues parar agora, por favor?"])
    func withdrawalsStopLocally(_ words: String) {
        let result = decide(words)
        #expect(result.stop && result.route == .local && result.actions.isEmpty)
    }

    @Test(arguments: ["podes cancelar a reunião?", "podes parar a música?", "podes parar de ler amanhã?",
                      "escreve podes parar", "a Ana perguntou se podes parar", "para o meu irmão"])
    func otherTargetsAndQuotedRequestsAreNotWithdrawals(_ words: String) {
        #expect(!StopPhrases.isStop(normalized: TextNormalizer.normalize(words), config: .default))
    }

    @Test func punctuationAndLiteralContentArePreserved() {
        #expect(!DeniedOrder.isExplicitVeto("não, envies"))
        #expect(!DeniedOrder.isExplicitVeto("não me, envies"))
        #expect(!DeniedOrder.isExplicitVeto("escreve não envies isto"))
        #expect(decide("escreve não envies isto").actions == [.typeText(text: "não envies isto", into: nil)])
    }
}
