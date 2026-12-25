import Foundation
import Testing

/// Transcripts as the recognizer writes them, with what the wake check must decide. Replayed as
/// final text and, word by word, as growing partial text.
struct WakeCorpusCase: CustomTestStringConvertible, Sendable {
    var text: String
    /// The request expected after the phrase; `nil` for a bare call. Ignored for negatives.
    var request: String?
    var wakes: Bool
    var note: String = ""

    var testDescription: String { "\(wakes ? "+" : "-") \(text)" }

    static func call(_ text: String, _ request: String? = nil) -> WakeCorpusCase {
        WakeCorpusCase(text: text, request: request, wakes: true)
    }

    static func not(_ text: String, _ note: String = "") -> WakeCorpusCase {
        WakeCorpusCase(text: text, request: nil, wakes: false, note: note)
    }
}

enum WakeCorpus {
    /// The suggested phrases of each language, as Ajustes starts.
    static let portuguesePhrases = ["Lumiere", "Oi Lumiere"]
    static let englishPhrases = ["Lumiere", "Hey Lumiere"]

    static let portuguese: [WakeCorpusCase] = [
        .call("Lumiere, abre o YouTube", "abre o YouTube"),
        .call("Lumiere abre o YouTube", "abre o YouTube"),
        .call("Oi Lumiere", nil),
        .call("Lumiere", nil),
        .call("Lumiere.", nil),
        .call("Oi Lumiere, que horas são?", "que horas são?"),
        .call("Oi, Lumiere, rola a página para baixo", "rola a página para baixo"),
        .call("ok Lumiere fecha essa aba", "fecha essa aba"),
        .call("então Lumiere manda um e-mail para a Ana", "manda um e-mail para a Ana"),
        .call("é Lumiere abre o Safari", "abre o Safari"),
        // Usual recognizer spellings of the name.
        .call("Lumierre, abre o Finder", "abre o Finder"),
        .call("Lumier abre o Spotify", "abre o Spotify"),
        .call("Lumier pausa a música", "pausa a música"),
        .call("Lummiere, toca a próxima", "toca a próxima"),
        .call("oi Lumierre", nil),
        .call("Lu miere abre o Mail", "abre o Mail"),
        // The name again inside the request is fine.
        .call("Lumiere, abre a pasta Lumiere", "abre a pasta Lumiere"),
        // A pause mark makes it a call even before a word that would make it a mention.
        .call("Lumiere, é verdade que vai chover?", "é verdade que vai chover?"),
        .call("Lumiere: de novo", "de novo"),
    ]

    static let portugueseNegatives: [WakeCorpusCase] = [
        .not("o time do Lumiere lançou a versão nova", "menção no meio"),
        .not("eu falei do Lumiere ontem"),
        .not("vamos visitar o palácio de Lumiere"),
        .not("Lumiere é lindo na primavera", "nome como sujeito"),
        .not("Lumiere fica perto de Paris"),
        .not("Lumiere foi construído por Luís XIV"),
        .not("Lumiere tem jardins enormes"),
        .not("Lumiere e Paris são caros"),
        .not("o Lumiere está aberto?"),
        .not("se eu disser Lumiere abre o YouTube ele abre", "citação"),
        .not("conversa com a Ana amanhã", "palavra parecida"),
        .not("a versão nova saiu"),
        .not("Versace abriu uma loja nova", "nome parecido"),
        .not("vê se a versa ali"),
        .not("oi Ana tudo bem"),
        .not("oi"),
        .not("ok"),
        .not("bom dia"),
        .not("Vessel abre a porta"),
        .not("ver se sai logo"),
        .not("Lumiere's jardim", "possessivo"),
    ]

    static let english: [WakeCorpusCase] = [
        .call("Lumiere, open YouTube", "open YouTube"),
        .call("Hey Lumiere", nil),
        .call("hey Lumiere what time is it", "what time is it"),
        .call("okay Lumiere scroll down", "scroll down"),
        .call("um Lumiere close this tab", "close this tab"),
        .call("Lumiere can you summarize this page", "can you summarize this page"),
        .call("Lumier open Safari", "open Safari"),
        .call("Lummiere new tab", "new tab"),
        .call("hey Lumiere, reply to that email", "reply to that email"),
        .call("Lumiere, is it going to rain?", "is it going to rain?"),
    ]

    static let englishNegatives: [WakeCorpusCase] = [
        .not("the Lumiere team shipped the update"),
        .not("I told Lumiere about it yesterday"),
        .not("we visited the palace of Lumiere"),
        .not("Lumiere is beautiful in spring"),
        .not("Lumiere was built in the 17th century"),
        .not("Lumiere has huge gardens"),
        .not("Lumiere and Paris are expensive"),
        .not("Lumiere's gardens are open"),
        .not("if I say Lumiere open YouTube it opens YouTube"),
        .not("there is an app called Lumiere"),
        .not("hey Anna how are you"),
        .not("hey"),
        .not("versatile tools are nice"),
        .not("verses of a poem"),
        .not("the vessels left the harbor"),
        .not("Versace opened a new store"),
    ]
}
