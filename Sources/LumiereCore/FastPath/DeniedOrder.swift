import Foundation

/// "Não" before a verb asks for the opposite: "não rola pra baixo", "não fecha a aba". A "não" with a pause after it answers
/// or corrects, and what follows is an order: "não, rola pra cima".
enum DeniedOrder {
    /// How `text` denies an order at its start; nil when it does not.
    enum Reading { case alone, withMoreAfter }

    static func reading(_ text: String) -> Reading? {
        let tokens = LiveSpeechTokens(text).tokens
        var index = 0
        while index < tokens.count {
            if opens(tokens, at: index) {
                let end = tokens[index...].firstIndex(where: \.punctuationAfter) ?? tokens.count - 1
                return end < tokens.count - 1 ? .withMoreAfter : .alone
            }
            guard leadIns.contains(tokens[index].word) || length(tokens, at: index) == 1 && tokens[index].punctuationAfter else { return nil }
            index += 1
        }
        return nil
    }

    // A second-person negative imperative in European Portuguese is a veto, not
    // an unknown spelling to send to the planner. Keep these out of the positive
    // command vocabulary: "envies" alone must never authorise sending anything.
    private static let vetoVerbs: Set<String> = [
        "abras", "feches", "cliques", "carregues", "envies", "mandes", "respondas",
        "publiques", "partilhes", "apagues", "elimines", "compres", "pagues",
        "confirmes", "aceites", "autorizes", "transfiras", "instales", "executes",
        "guardes", "copies", "coles", "escrevas", "subas", "descas", "desloques",
        "roles", "avances", "recues", "mudes", "troques", "ligues", "desligues",
        "pares", "canceles", "facas",
    ]

    static let portugueseNegations: Set<String> = ["nao", "nunca", "jamais", "nem"]

    /// Check only a leading refusal; text after a writing/search verb is data.
    /// Keep the original punctuation: "não, abre" is a correction, not a veto.
    static func isExplicitVeto(_ original: String) -> Bool {
        let tokens = LiveSpeechTokens(original).tokens
        var i = 0
        while i < tokens.count && leadIns.contains(tokens[i].word) { i += 1 }
        guard i < tokens.count, portugueseNegations.contains(tokens[i].word),
              !tokens[i].punctuationAfter else { return false }
        i += 1
        while i < tokens.count && between.contains(tokens[i].word) {
            guard !tokens[i].punctuationAfter else { return false }
            i += 1
        }
        return i < tokens.count && vetoVerbs.contains(tokens[i].word)
    }

    /// Whether word `index` denies the verb right after it.
    static func opens(_ tokens: [LiveSpeechToken], at index: Int) -> Bool {
        let length = length(tokens, at: index)
        guard length > 0, !tokens[index..<index + length].contains(where: \.punctuationAfter) else { return false }
        var next = index + length
        while next < tokens.count, between.contains(tokens[next].word) { next += 1 }
        return next < tokens.count && (verbs.contains(tokens[next].word) || vetoVerbs.contains(tokens[next].word))
    }

    /// How many words the denial takes at `index`; 0 when there is none. "Don't" is read as two.
    private static func length(_ tokens: [LiveSpeechToken], at index: Int) -> Int {
        if ["nao", "nunca", "jamais", "nem", "never", "dont"].contains(tokens[index].word) { return 1 }
        guard index + 1 < tokens.count else { return 0 }
        return ["don t", "do not"].contains(tokens[index].word + " " + tokens[index + 1].word) ? 2 : 0
    }

    private static let leadIns: Set<String> = [
        "por", "favor", "please", "voce", "you", "agora", "now", "ok", "okay", "entao", "ai", "e", "and", "mas", "but", "olha", "para", "mim",
    ]
    private static let between: Set<String> = ["me", "se", "nos", "lhe", "lhes", "o", "a", "os", "as", "mais", "ever"]
    /// Every order, in the forms said after a denial, and what asks for one: "não quero que role", "não precisa rolar", "não é
    /// pra rolar".
    private static let verbs: Set<String> = CalledByName.imperatives.union(LiveSpeechSegmenter.actionVerbs)
        .union(LiveSpeechSegmenter.stopVerbs).union(MediaCommands.continuousScrollWords)
        .union(ActionVerbs.forms(["rolar", "descer", "subir", "pausar", "tocar", "pular", "avancar", "voltar", "abrir", "fechar", "trocar", "mudar"]))
        .union(["quero", "queria", "precisa", "precisava", "e", "era", "pode", "deve", "fica", "fique", "vai", "va", "want", "need", "go", "keep"])
}
