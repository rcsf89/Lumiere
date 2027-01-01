import Foundation
import LumiereCore

/// A read-only claim made by the selected local server at one instant.
/// A loaded model may still be busy or unable to generate, and a model that
/// is not loaded may load lazily. Neither status is proof of offline execution.
/// Keep this value in the explicit connection diagnostic, never in routing,
/// capability authorisation, persistent preferences or an automatic warm-up.
public enum LocalModelResidency: String, Hashable, Codable, Sendable {
    case advertisedLoaded
    case advertisedNotLoaded
    case unknown

    // Both metadata GETs in the explicit local diagnostic use this limit at
    // the HTTP delegate, before accumulating the received body.
    static let maximumResponseBytes = 1_048_576

    static func oversizedCatalogMessage(language: InterfaceLanguage = .current()) -> String {
        switch language {
        case .portuguese: "O catálogo local excedeu o limite de 1 MiB. Não foi possível verificar o modelo. Não foi enviado um pedido de geração."
        case .english: "The local catalog exceeded the 1 MiB limit. The model could not be verified. No generation was requested."
        case .spanish: "El catálogo local superó el límite de 1 MiB. No se pudo verificar el modelo. No se solicitó generación."
        case .french: "Le catalogue local a dépassé la limite de 1 Mio. Le modèle n’a pas pu être vérifié. Aucune génération demandée."
        case .german: "Der lokale Katalog überschritt das Limit von 1 MiB. Das Modell konnte nicht geprüft werden. Keine Generierung angefordert."
        case .japanese: "ローカルモデル一覧が 1 MiB の上限を超えました。モデルは未確認です。生成リクエストは送信していません。"
        case .chinese: "本地模型列表超过 1 MiB 限制。无法验证模型。未发送生成请求。"
        }
    }

    /// Short, inert diagnostic messages for the seven interface languages.
    /// No server content, model identifier, endpoint or private metadata enters the UI.
    public func interfaceMessage(language: InterfaceLanguage = .current()) -> String {
        switch (self, language) {
        case (.advertisedLoaded, .portuguese): "Modelo anunciado e carregado em memória, segundo o servidor. Sem teste de geração, visão ou funcionamento offline."
        case (.advertisedNotLoaded, .portuguese): "Modelo anunciado mas não carregado, segundo o servidor. O primeiro pedido pode ser lento. Sem teste de geração, visão ou funcionamento offline."
        case (.unknown, .portuguese): "Modelo anunciado; estado em memória por confirmar. Sem teste de geração, visão ou funcionamento offline."
        case (.advertisedLoaded, .english): "Model advertised and loaded, according to the server. Generation, vision and offline operation were not tested."
        case (.advertisedNotLoaded, .english): "Model advertised but not loaded, according to the server. The first request may be slow. Generation, vision and offline operation were not tested."
        case (.unknown, .english): "Model advertised; memory status unconfirmed. Generation, vision and offline operation were not tested."
        case (.advertisedLoaded, .spanish): "Modelo anunciado y cargado en memoria según el servidor. No se han probado la generación, la visión ni el uso sin conexión."
        case (.advertisedNotLoaded, .spanish): "Modelo anunciado pero no cargado, según el servidor. La primera petición puede tardar. No se han probado la generación, la visión ni el uso sin conexión."
        case (.unknown, .spanish): "Modelo anunciado; estado en memoria sin confirmar. No se han probado la generación, la visión ni el uso sin conexión."
        case (.advertisedLoaded, .french): "Modèle annoncé et chargé en mémoire selon le serveur. Génération, vision et fonctionnement hors ligne non testés."
        case (.advertisedNotLoaded, .french): "Modèle annoncé mais non chargé, selon le serveur. La première requête peut être lente. Génération, vision et fonctionnement hors ligne non testés."
        case (.unknown, .french): "Modèle annoncé ; état en mémoire non confirmé. Génération, vision et fonctionnement hors ligne non testés."
        case (.advertisedLoaded, .german): "Modell laut Server aufgeführt und geladen. Textgenerierung, Bildverarbeitung und Offlinebetrieb wurden nicht getestet."
        case (.advertisedNotLoaded, .german): "Modell laut Server aufgeführt, aber nicht geladen. Die erste Anfrage kann länger dauern. Textgenerierung, Bildverarbeitung und Offlinebetrieb wurden nicht getestet."
        case (.unknown, .german): "Modell gemeldet; Ladestatus unbestätigt. Textgenerierung, Bildverarbeitung und Offlinebetrieb wurden nicht getestet."
        case (.advertisedLoaded, .japanese): "サーバーはモデルが一覧にあり、メモリに読み込まれていると報告しています。生成、画像認識、オフライン動作は未検証です。"
        case (.advertisedNotLoaded, .japanese): "サーバーの報告では、モデルは一覧にありますが、メモリには読み込まれていません。初回の応答が遅くなる場合があります。生成、画像認識、オフライン動作は未検証です。"
        case (.unknown, .japanese): "モデルは一覧にありますが、読み込み状態は未確認です。生成、画像認識、オフライン動作は未検証です。"
        case (.advertisedLoaded, .chinese): "服务器列出了模型，并报告已加载到内存。未测试生成、视觉或离线运行能力。"
        case (.advertisedNotLoaded, .chinese): "据服务器报告，模型已列出但尚未加载到内存。首次请求可能较慢。未测试生成、视觉或离线运行能力。"
        case (.unknown, .chinese): "模型已列出，内存加载状态尚未确认。未测试生成、视觉或离线运行能力。"
        }
    }

    /// Native management metadata is only defined on the standard /v1 presets,
    /// not arbitrary reverse-proxy/custom paths. No discovery, alternate port,
    /// relative redirect, query parameter or model ID is sent.
    static func nativeEndpoint(at base: URL, server: String) -> URL? {
        guard let numeric = SessionProviderPolicy.numericLoopback(base),
              var parts = URLComponents(url: numeric, resolvingAgainstBaseURL: false),
              parts.percentEncodedPath == "/v1" || parts.percentEncodedPath == "/v1/" else { return nil }
        switch server {
        case "ollama": parts.path = "/api/ps"
        case "lmstudio": parts.path = "/api/v1/models"
        default: return nil
        }
        parts.queryItems = nil
        parts.fragment = nil
        return parts.url
    }

    private struct OllamaList: Decodable {
        struct Model: Decodable {
            let name: String?
            let model: String?
        }
        let models: [Model]
    }

    private struct StudioList: Decodable {
        struct Model: Decodable {
            struct Instance: Decodable { let id: String }
            let key: String
            let type: String
            let loadedInstances: [Instance]

            enum CodingKeys: String, CodingKey {
                case key, type
                case loadedInstances = "loaded_instances"
            }
        }
        let models: [Model]
    }

    /// Defense in depth for injected transports: reject an oversized received
    /// body before decoding. The production bounded HTTP lane also checks every
    /// fragment before accumulating it. Schema errors or ambiguous aliases
    /// leave the result unknown; no messages from the server are displayed.
    static func fromNativeResponse(_ body: Data, server: String, selectedID: String) -> Self {
        guard body.count <= maximumResponseBytes, !Task.isCancelled, validID(selectedID) else { return .unknown }
        let decoder = JSONDecoder()
        switch server {
        case "ollama":
            // /api/ps lists currently resident models, independent of /v1/models.
            // The :latest default is applied only to the last path segment.
            guard let list = try? decoder.decode(OllamaList.self, from: body),
                  let selected = ollamaID(selectedID) else { return .unknown }
            var found = false
            for row in list.models {
                guard !Task.isCancelled else { return .unknown }
                let a = row.name.flatMap(ollamaID)
                let b = row.model.flatMap(ollamaID)
                if (row.name != nil && a == nil) || (row.model != nil && b == nil) { return .unknown }
                if let a, let b, a != b { return .unknown }
                guard let id = a ?? b else { return .unknown }
                if id == selected { found = true }
            }
            return found ? .advertisedLoaded : .advertisedNotLoaded
        case "lmstudio":
            // /api/v1/models supplies a model key and loaded instance IDs. A download
            // is not a loaded instance. A similarly named or custom alias is not
            // proof that the selected ID is loaded.
            guard let list = try? decoder.decode(StudioList.self, from: body) else { return .unknown }
            var keys = Set<String>()
            var instanceIDs = Set<String>()
            var selectedKey: StudioList.Model?
            var selectedInstanceOwner: StudioList.Model?
            for row in list.models {
                guard !Task.isCancelled, validID(row.key), !row.type.isEmpty,
                      keys.insert(row.key).inserted else { return .unknown }
                if row.key == selectedID { selectedKey = row }
                for instance in row.loadedInstances {
                    guard validID(instance.id), instanceIDs.insert(instance.id).inserted else { return .unknown }
                    if instance.id == selectedID { selectedInstanceOwner = row }
                }
            }
            if let owner = selectedInstanceOwner {
                guard owner.type == "llm", selectedKey == nil || selectedKey?.key == owner.key else { return .unknown }
                return .advertisedLoaded
            }
            if let key = selectedKey, key.type == "llm", key.loadedInstances.isEmpty {
                return .advertisedNotLoaded
            }
            return .unknown
        default:
            return .unknown
        }
    }

    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 1024 && !value.contains(where: \.isWhitespace)
            && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    private static func ollamaID(_ value: String) -> String? {
        guard validID(value), let last = value.split(separator: "/", omittingEmptySubsequences: false).last,
              !last.isEmpty else { return nil }
        return last.contains(":") ? value : value + ":latest"
    }
}
