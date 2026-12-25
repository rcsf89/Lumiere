import Testing
@testable import LumiereRuntime

@Suite("Stop-only listening in European Portuguese")
struct PortugueseStopListenerTests {
    @Test(arguments: ["não desças", "não desças para baixo", "não subas para cima",
                      "por favor, nunca desloques para baixo", "podes cancelar isso", "não faças isto"])
    func stopsInsteadOfStartingADeniedDirection(_ text: String) {
        #expect(ContinuousCommandSpotter.command(in: text, isFinal: false) == .stop)
        #expect(ContinuousCommandSpotter.command(in: text, isFinal: true) == .stop)
    }

    @Test func correctionRemainsADirection() {
        #expect(ContinuousCommandSpotter.command(in: "não, desce para baixo", isFinal: true) == .direction(up: false))
        #expect(ContinuousCommandSpotter.command(in: "agora para cima", isFinal: true) == .direction(up: true))
    }

    @Test(arguments: ["podes cancelar isso", "não continues", "fica por aqui", "não faças isto"])
    func withdrawsRunningRequestWithoutApproval(_ text: String) {
        #expect(RequestStopSpotter.reading(of: text, isFinal: true) == .command(.stop))
        if case let .answer(answer, _) = RequestStopSpotter.reading(of: text, isFinal: true, names: nil, question: ExpectedAnswer()) {
            #expect(ConfirmationMatcher.isRefusal(answer.words))
        }
    }
}
