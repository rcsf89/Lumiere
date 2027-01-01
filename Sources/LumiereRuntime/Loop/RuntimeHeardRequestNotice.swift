import Foundation
import LumiereCore

/// Only a small inert excerpt crosses into the caption, never a command, URL
/// target, format string, or language selector. The separate spoken result keeps
/// its existing wording. Do not retain the full transcript as presentation state.
struct RuntimeHeardRequestNotice: RuntimeCapsuleMessage {
    let excerpt: String

    init(heard: String) {
        // Bound scalar work first: a single apparent character can contain a
        // large number of combining scalars. Never traverse the whole request.
        let scalars = Array(heard.unicodeScalars.prefix(241))
        var singleLine = ""
        var pendingSpace = false
        for scalar in scalars.prefix(240) {
            switch scalar.value {
            case 0...0x20, 0x7f...0x9f, 0x2028...0x2029:
                pendingSpace = !singleLine.isEmpty
            case 0x061c, 0x200e...0x200f, 0x202a...0x202e, 0x2066...0x2069:
                continue // directional overrides/isolates cannot change the surrounding sentence
            default:
                if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    pendingSpace = !singleLine.isEmpty
                } else {
                    if pendingSpace { singleLine.append(" "); pendingSpace = false }
                    singleLine.unicodeScalars.append(scalar)
                }
            }
        }
        guard !singleLine.isEmpty else { excerpt = ""; return }
        if singleLine.count > 60 || scalars.count > 240 {
            excerpt = String(singleLine.prefix(59)) + "…"
        } else {
            excerpt = singleLine
        }
    }

    func text(for language: InterfaceLanguage) -> String {
        if excerpt.isEmpty {
            return switch language {
            case .portuguese: "Não percebi o pedido. Não fiz nada."
            case .english: "I did not understand the request. I did nothing."
            case .spanish: "No he entendido la solicitud. No he hecho nada."
            case .french: "Je n’ai pas compris la demande. Je n’ai rien fait."
            case .german: "Ich habe die Anfrage nicht verstanden. Ich habe nichts ausgeführt."
            case .japanese: "リクエストを理解できませんでした。何も実行していません。"
            case .chinese: "未能理解请求。未执行任何操作。"
            }
        }
        return switch language {
        case .portuguese: "Não percebi o pedido «\(excerpt)». Não fiz nada."
        case .english: "I did not understand the request “\(excerpt)”. I did nothing."
        case .spanish: "No he entendido la solicitud «\(excerpt)». No he hecho nada."
        case .french: "Je n’ai pas compris la demande « \(excerpt) ». Je n’ai rien fait."
        case .german: "Ich habe die Anfrage „\(excerpt)“ nicht verstanden. Ich habe nichts ausgeführt."
        case .japanese: "リクエスト「\(excerpt)」を理解できませんでした。何も実行していません。"
        case .chinese: "未能理解请求“\(excerpt)”。未执行任何操作。"
        }
    }
}
