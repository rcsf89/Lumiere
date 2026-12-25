import Testing
@testable import LumiereRuntime

@Suite("Spoken messages preserve explicit Portuguese variants")
struct SpokenMessagesPortugalTests {
    private func variants(_ message: ([String]) -> String, portugal: String, brazil: String, english: String) {
        #expect(message(["pt-PT"]) == portugal)
        #expect(message(["pt_PT"]) == portugal)
        #expect(message(["pt-BR"]) == brazil)
        #expect(message(["en-US"]) == english)
    }

    @Test func statusAndApplications() {
        variants({ SpokenMessages.targetChanged(preferredLanguages: $0) },
                 portugal: "A janela mudou quando ia clicar. Tenta novamente.",
                 brazil: "A janela mudou enquanto eu ia clicar. Tente de novo.",
                 english: "The window changed while I was about to click. Try again.")
        variants({ SpokenMessages.pressEscapeAgainToStop(preferredLanguages: $0) },
                 portugal: "Carrega novamente em Esc para parar",
                 brazil: "Aperte Esc de novo para parar",
                 english: "Press Esc again to stop")
        variants({ SpokenMessages.dragStopped(preferredLanguages: $0) },
                 portugal: "Interrompi o arrastamento a meio.",
                 brazil: "Parei o arraste no meio.",
                 english: "I stopped the drag halfway.")
        variants({ SpokenMessages.playing(title: "São Paulo", preferredLanguages: $0) },
                 portugal: "A reproduzir: São Paulo",
                 brazil: "Tocando: São Paulo",
                 english: "Playing: São Paulo")
        variants({ SpokenMessages.applicationNotFound(name: "Meu App", preferredLanguages: $0) },
                 portugal: "Não encontrei a aplicação “Meu App”.",
                 brazil: "Não achei o app “Meu App”.",
                 english: "I could not find the app “Meu App”.")
        variants({ SpokenMessages.applicationNotRunning(name: "Meu App", preferredLanguages: $0) },
                 portugal: "A aplicação “Meu App” não está aberta.",
                 brazil: "O app “Meu App” não está aberto.",
                 english: "The app “Meu App” is not open.")
        variants({ SpokenMessages.unsupportedAddress(scheme: "file", preferredLanguages: $0) },
                 portugal: "Só abro endereços web (http e https).",
                 brazil: "Só abro endereços de site (http e https).",
                 english: "I only open web addresses (http and https).")
    }

    @Test func confirmationInstructionsKeepTheExactShortcutAndWords() {
        variants({ SpokenMessages.howToConfirm(shortcut: nil, saying: "pode apagar", preferredLanguages: $0) },
                 portugal: "Para confirmar, clica no botão",
                 brazil: "Para confirmar, clique no botão",
                 english: "To confirm, click the button")
        variants({ SpokenMessages.howToConfirm(shortcut: "Ctrl+Space", saying: nil, preferredLanguages: $0) },
                 portugal: "Para confirmar, clica no botão",
                 brazil: "Para confirmar, clique no botão",
                 english: "To confirm, click the button")
        variants({ SpokenMessages.howToConfirm(shortcut: "Ctrl+Space", saying: "pode apagar", preferredLanguages: $0) },
                 portugal: "Clica no botão ou mantém Ctrl+Space premido e diz “pode apagar”",
                 brazil: "Clique no botão ou segure Ctrl+Space e diga “pode apagar”",
                 english: "Click the button, or hold Ctrl+Space and say “pode apagar”")
        variants({ SpokenMessages.howToConfirm(calling: "Lumière", preferredLanguages: $0) },
                 portugal: "Clica no botão ou diz “Lumière, confirmar”",
                 brazil: "Clique no botão ou diga “Lumière, confirmar”",
                 english: "Click the button, or say “Lumière, confirm”")
        variants({ SpokenMessages.answerWithTheShortcut("Ctrl+Space", saying: "pode mandar", preferredLanguages: $0) },
                 portugal: "Mantém Ctrl+Space premido e diz “pode mandar”",
                 brazil: "Segure Ctrl+Space e diga “pode mandar”",
                 english: "Hold Ctrl+Space and say “pode mandar”")
    }

    @Test func incompleteRequestsAndNoActionRemainExplicit() {
        variants({ SpokenMessages.requestNotUnderstood(heard: "Você agora", preferredLanguages: $0) },
                 portugal: "Não percebi o pedido “Você agora”. Não fiz nada.",
                 brazil: "Não entendi o pedido “Você agora”. Não fiz nada.",
                 english: "I didn't understand the request “Você agora”. I did nothing.")
        variants({ SpokenMessages.notARequest(.nothingHeard, preferredLanguages: $0) },
                 portugal: "Não ouvi nenhum pedido. Mantém o atalho premido e diz o que queres fazer, por exemplo: “abre o Notas”.",
                 brazil: "Não ouvi um pedido. Segure o atalho e diga o que fazer, por exemplo: “abre o Notas”.",
                 english: "I did not hear a request. Hold the shortcut and say what to do, for example: “open Notes”.")
        variants({ SpokenMessages.notARequest(.incomplete, preferredLanguages: $0) },
                 portugal: "O pedido ficou a meio. Repete-o por inteiro, por exemplo: “abre o Notas”.",
                 brazil: "O pedido ficou pela metade. Diga de novo, inteiro, por exemplo: “abre o Notas”.",
                 english: "The request was cut short. Say it again in full, for example: “open Notes”.")
        variants({ SpokenMessages.notARequest(.notACommand, preferredLanguages: $0) },
                 portugal: "Não percebi isso como um pedido. Começa por dizer o que queres fazer, por exemplo: “abre o Notas e escreve…”.",
                 brazil: "Não entendi isso como um pedido. Comece pelo que fazer, por exemplo: “abre o Notas e escreve…”.",
                 english: "I did not take that as a request. Start with what to do, for example: “open Notes and write…”.")
        variants({ SpokenMessages.openedApplicationNotInFront("Meu App", preferredLanguages: $0) },
                 portugal: "A aplicação Meu App não ficou em primeiro plano a tempo, por isso não usei o atalho. Tenta novamente.",
                 brazil: "O app Meu App não ficou na frente a tempo, então não usei o atalho. Tente de novo.",
                 english: "Meu App did not come to the front in time, so I did not use the shortcut. Try again.")
        variants({ SpokenMessages.searchedInBrowser(preferredLanguages: $0) },
                 portugal: "Fiz a pesquisa no navegador",
                 brazil: "Pesquisei no navegador",
                 english: "Searched in the browser")
        variants({ SpokenMessages.newItemNotCreated(preferredLanguages: $0) },
                 portugal: "Não consegui criar o novo item, por isso não escrevi no que já estava aberto.",
                 brazil: "Não consegui criar o item novo, então não escrevi no que já estava aberto.",
                 english: "I couldn't create the new item, so I didn't write into the one already open.")
        variants({ SpokenMessages.repeatedOnce(preferredLanguages: $0) },
                 portugal: "Fiz isso apenas uma vez. Se querias repetir, volta a pedir.",
                 brazil: "Fiz isso uma vez só. Se era para repetir, peça de novo.",
                 english: "I did that only once. If you wanted it repeated, ask again.")
        variants({ SpokenMessages.repeatedOnce(times: 3, preferredLanguages: $0) },
                 portugal: "Fiz isso 3 vezes, como pediste. Se querias repetir mais vezes, volta a pedir.",
                 brazil: "Fiz isso 3 vezes, como você pediu. Se era para repetir mais, peça de novo.",
                 english: "I did that 3 times, as you asked. If you wanted more, ask again.")
        variants({ SpokenMessages.textNotKept(preferredLanguages: $0) },
                 portugal: "Não consegui manter o texto no campo: ficou vazio ou não mudou.",
                 brazil: "Não consegui deixar o texto no campo: ele ficou vazio ou não mudou.",
                 english: "I couldn't keep the text in the field: it ended up empty or unchanged.")
    }
}
