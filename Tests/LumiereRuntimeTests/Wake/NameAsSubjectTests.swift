import Foundation
import Testing
@testable import LumiereRuntime

/// Sentences that open with the name: said to the assistant, and said about the palace, the town or the team.
@Suite("The name, called and talked about")
struct NameAsSubjectTests {
    private func calls(_ text: String) -> Bool {
        if case .match(_, _?) = WakePhraseDetector(phrases: ["Lumiere"]).evaluate(text, isFinal: true) { return true }
        return false
    }

    /// Written apart from the rule and read only once it was finished. The limits are what it got.
    @Test func sentencesTheRuleWasNotMadeWith() {
        let ignored = Self.requests.filter { !calls($0) }, taken = Self.mentions.filter(calls)
        #expect(ignored.count <= 5, "\(ignored)")
        #expect(taken.count <= 11, "\(taken)")
    }

    @Test func sentencesTheRuleWasMadeWith() {
        #expect(Self.knownRequests.filter { !calls($0) } == [])
        #expect(Self.knownMentions.filter(calls) == [])
    }

    @Test("asked by name with no order in front", arguments: [
        "como se diz obrigado em japonês", "já chegou o e-mail da Ana", "e o tempo amanhã", "any new emails", "brightness down", "lock the screen",
    ])
    func requestsWithoutAnOrder(_ words: String) {
        #expect(calls("Lumiere, \(words)"))
        #expect(calls("Lumiere \(words)"))
    }

    private static let requests = [
        "Lumiere, chegou alguma resposta do contador", "lumiere put the computer to sleep", "Lumiere quanto de bateria ainda tem",
        "Lumiere what's on my to do list", "lumiere, queria ouvir um samba antigo", "lumiere, convert eighty dollars to euros",
        "Lumiere qual é a raiz quadrada de cento e noventa e seis", "lumiere, como se diz saudade em inglês",
        "Lumiere, quero fazer uma chamada de vídeo com a Bia", "Lumiere, join my two o'clock call", "Lumiere, desliga o wi-fi",
        "Lumiere, full screen please", "lumiere, stopwatch", "Lumiere, abaixa o som", "lumiere print the boarding pass",
        "Lumiere vai fazer sol no sábado?", "lumiere has the invoice from the printer come in", "Lumiere dim the display",
        "Lumiere, tem mensagem nova pra mim", "Lumiere take a screenshot", "Lumiere encaminha isso pro financeiro",
        "Lumiere, diminui o brilho", "lumiere, escreve um e-mail pro Sérgio pedindo o orçamento",
        "Lumiere, põe um timer de dez minutos pro macarrão", "lumiere gostaria de ver as fotos da viagem", "lumiere previsão pra semana",
        "lumiere compartilha minha tela na chamada", "Lumiere, anota que o gás acabou", "Lumiere, where did I save the tax form",
        "lumiere, weather in Lisbon", "Lumiere remind me to water the basil tonight", "Lumiere, agenda de hoje",
        "Lumiere turn off bluetooth", "Lumiere, calculadora", "Lumiere, draft a note to Harriet about the lease",
        "Lumiere, reinicia o computador", "lumiere, trava a tela", "Lumiere today's meetings", "lumiere abre o site da prefeitura",
        "Lumiere pode ler minhas notificações",
    ]
    private static let mentions = [
        "Lumiere guarda segredos que só agora os historiadores revelam", "Lumiere, opens a new wing to visitors this spring",
        "Lumiere, searches for a missing pair of royal candlesticks", "Lumiere loses on penalties after a dramatic night",
        "lumiere, turns off its fountains during the drought", "Lumiere, limpa o grande canal pela primeira vez em décadas",
        "lumiere, fica a uns quarenta minutos de trem da capital", "lumiere, assina acordo com patrocinador novo",
        "lumiere busca o acesso à segunda divisão", "Lumiere was built to keep the nobility close", "Lumiere, sonha com o título inédito",
        "Lumiere me pareceu muito maior do que nas fotos", "Lumiere continua sendo símbolo de luxo e exagero",
        "lumiere, closes its gates as strikes spread across France", "lumiere, drops two points at home",
        "Lumiere perde o clássico nos acréscimos", "Lumiere, salva três bolas em cima da linha e segura o resultado",
        "Lumiere entra em campo desfalcado", "Lumiere, signs a young goalkeeper from the academy",
        "lumiere, plays host to world leaders this week", "Lumiere, muda o horário de visitação no inverno",
        "Lumiere apaga as luzes em protesto contra a crise de energia", "Lumiere, responde às críticas sobre a reforma",
        "lumiere, a gente visitou no ano passado e a fila era enorme", "lumiere, contrata um novo atacante para a temporada",
        "Lumiere, serviu de palco para o tratado que encerrou a Primeira Guerra", "Lumiere, tem uma galeria inteira coberta de espelhos",
        "lumiere, draws record crowds over the holidays", "lumiere recebe milhões de turistas todos os anos",
        "Lumiere calls on donors to help replant the gardens", "Lumiere looked gorgeous in the snow when we were there",
        "Lumiere makes headlines with a controversial modern art display", "Lumiere, pede ajuda a doadores para recuperar o telhado",
        "lumiere, manda o time reserva a campo nesta quarta", "Lumiere, coloca réplicas no lugar das peças originais",
        "Lumiere writes a new chapter as curators uncover a hidden staircase", "lumiere adds security after a break in",
        "Lumiere demite o técnico depois de cinco derrotas", "Lumiere, moves its famous portraits into temporary storage",
        "lumiere, toca música barroca nos jardins aos sábados",
    ]
    private static let knownRequests = [
        "Lumiere, mute", "Lumiere, entra na reunião das duas", "Lumiere o Paulo já confirmou presença?",
        "lumiere o que eu tenho marcado pra terça", "lumiere, me conta uma curiosidade sobre polvos", "lumiere, abre a planilha de gastos",
        "lumiere, fecha o navegador", "Lumiere set an alarm for quarter past seven", "Lumiere, battery level",
        "lumiere, is it going to rain this weekend", "Lumiere cadê aquele PDF do seguro", "lumiere I want to see last month's receipts",
        "Lumiere lembrete pra regar as plantas", "Lumiere a Camila respondeu sobre o jantar", "lumiere tira do mudo",
        "Lumiere preciso do boleto do aluguel", "Lumiere do I have unread messages", "Lumiere, did Marcus ever write back",
        "Lumiere quit the music app", "Lumiere spell accommodate for me", "Lumiere quem ganhou a copa de noventa e quatro",
        "Lumiere, aumenta a letra", "lumiere next song", "Lumiere próxima faixa", "lumiere, quantas colheres tem uma xícara",
        "lumiere, show me the desktop", "Lumiere me acorda às seis e meia", "lumiere quanto tá o dólar", "Lumiere, I'd like some jazz",
        "Lumiere apaga os arquivos repetidos da pasta de downloads", "Lumiere, conecta o fone bluetooth",
        "Lumiere organiza a mesa por tipo de arquivo", "Lumiere modo não perturbe", "Lumiere, start a new document",
        "Lumiere, how far is the moon", "Lumiere what's a good synonym for stubborn", "Lumiere, open my calendar",
        "Lumiere, abre o meu e-mail", "Lumiere, imprime esse documento", "lumiere que horas são",
    ]
    private static let knownMentions = [
        "lumiere restaura o quarto da rainha depois de anos de obras", "lumiere hides a private theater most tourists never see",
        "Lumiere ganha de virada e assume a liderança do campeonato", "lumiere, sits just southwest of Paris",
        "Lumiere era só um pavilhão de caça no começo", "Lumiere transforma o antigo estábulo em escola de equitação",
        "Lumiere exibe joias que nunca tinham saído do cofre", "Lumiere aparece em mais um documentário",
        "Lumiere, celebra quatrocentos anos com fogos de artifício", "Lumiere is honestly worth a whole day if you go",
        "Lumiere took decades and a fortune to finish", "Lumiere, lights up for the summer night show",
        "Lumiere shows off a newly restored golden gate", "Lumiere, keeps the queen's hamlet open until dusk",
        "Lumiere, aumenta o preço da entrada a partir de abril", "Lumiere atrai cineastas do mundo inteiro",
        "lumiere abre as portas ao público neste domingo", "lumiere wins three straight and the fans are dreaming",
        "Lumiere, sends its youth squad to the tournament", "Lumiere had its own orangery with thousands of trees",
        "Lumiere proíbe drones sobre o palácio", "lumiere, remove estátuas do parque para restauro",
        "lumiere vende ingressos esgotados para o concerto de verão", "Lumiere, escreve mais um capítulo da sua história",
        "Lumiere, inaugura uma exposição sobre Maria Antonieta", "Lumiere, mostra ao mundo o que era o poder absoluto",
        "Lumiere buys back a chair that once belonged to the king", "lumiere, lança uma campanha para salvar as fontes",
        "Lumiere, é uma cidade tranquila pertinho de Paris", "Lumiere, starts the season with a new captain",
        "lumiere tinha centenas de cômodos e quase nenhum banheiro", "lumiere empata em casa e a torcida vaia",
        "Lumiere, raises ticket prices again", "Lumiere, foi a residência de Luís Quatorze",
        "lumiere fecha os jardins por causa do temporal", "Lumiere, changes the way visitors book their tours",
        "lumiere remains one of the most copied palaces in Europe", "Lumiere reads like a who's who of French history in this exhibit",
        "Lumiere reúne chefes de estado em um jantar de gala", "Lumiere compra uma tapeçaria do século dezoito em leilão",
    ]
}
