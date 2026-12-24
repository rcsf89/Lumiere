import Foundation
import VersaillesCore

/// What OpenCode asks of a text request besides the key.
public enum OpenCodeSession {
    public static let header = "x-opencode-session"
    /// Anonymous ID for one logical conversation, inherited by its child tasks.
    /// A caller outside the coordinator gets an independent ID per generation.
    @TaskLocal public static var conversationID: UUID?

    static func headers(for url: URL, conversation: UUID) -> [String: String] {
        guard url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, OpenCodeRefusal.isOpenCode(url) else { return [:] }
        // Identify this client honestly; never claim to be OpenCode's own app.
        #if os(Windows)
        return [header: conversation.uuidString, "User-Agent": "Lumiere-Windows"]
        #else
        return [header: conversation.uuidString, "User-Agent": "Versailles"]
        #endif
    }
}

/// OpenCode's refusals that have an explanation of their own. The raw value takes the place of the server's text,
/// whose link carries the person's account number.
public enum OpenCodeRefusal: String, CaseIterable, Sendable {
    case noBalance = "OpenCode: no API balance"
    case goLimit = "OpenCode: Go plan limit reached"
    case modelOff = "OpenCode: model turned off in the account"
    case goModelUnavailable = "OpenCode Go: model unavailable for this client"

    private static let modelOffMark = "Model access is disabled"

    static func isOpenCode(_ url: URL) -> Bool { url.host?.lowercased() == "opencode.ai" }

    public init?(status: Int, body: String, url: URL) {
        guard Self.isOpenCode(url) else { return nil }
        let isGo = url.path.hasPrefix("/inference/go/")
        switch status {
        case 402: self = isGo ? .goLimit : .noBalance
        case 429 where isGo: self = .goLimit
        case 403 where body.contains(Self.modelOffMark): self = .modelOff
        case 400, 403, 404, 422:
            let text = body.lowercased()
            let modelRefusal = ["model_not_found", "model not found", "unknown model", "model is not available",
                                "model is not supported", "only available in opencode", "only available to opencode",
                                "only available through opencode", "only available within opencode"]
            guard isGo, modelRefusal.contains(where: { text.contains($0) }) else { return nil }
            self = .goModelUnavailable
        default: return nil
        }
    }

    /// The refusal behind an error that `explaining` already went through.
    public init?(_ error: any Error) {
        guard case let .http(_, preview)? = error as? VersaillesError else { return nil }
        self.init(rawValue: preview)
    }

    /// `error` from a request to `url`, without the account address and with a known refusal named.
    static func explaining(_ error: any Error, from url: URL) -> any Error {
        guard isOpenCode(url), let known = error as? VersaillesError else { return error }
        switch known {
        case let .http(status, preview):
            let refusal = OpenCodeRefusal(status: status, body: preview, url: url)
            return VersaillesError.http(status: status, bodyPreview: refusal?.rawValue ?? withoutAccount(preview))
        case let .providerUnavailable(detail):
            // An error sent in the middle of the answer has no status.
            if detail.contains(modelOffMark) { return VersaillesError.http(status: 403, bodyPreview: Self.modelOff.rawValue) }
            return VersaillesError.providerUnavailable(withoutAccount(detail))
        default:
            return error
        }
    }

    private static func withoutAccount(_ text: String) -> String {
        text.replacingOccurrences(of: #"opencode\.ai/console/[^\s"]*"#, with: "opencode.ai/console", options: .regularExpression)
    }
}
