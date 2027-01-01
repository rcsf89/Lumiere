import Foundation
import LumiereCore
import LumiereProviders

/// Which model providers may enter a session. This is not a system-wide
/// firewall: a program listening on the port is controlled by its operator.
public enum SessionProviderPolicy: String, Codable, Hashable, Sendable {
    case configured
    case localOnly

    /// On Windows, selecting a named local preset never enables redirects, hosted
    /// model aliases or credentials merely because other configured providers are allowed.
    func routePolicy(for entry: ConfiguredProvider) -> SessionProviderPolicy {
        #if os(Windows)
        if entry.options["localServer"] != nil || ["ollama", "lmstudio"].contains(entry.id.rawValue.lowercased()) {
            return .localOnly
        }
        #endif
        return self
    }

    /// A remote entry may remain saved for another mode but cannot be warmed,
    /// read keys, or receive any request (including via a fallback) in this one.
    public func select(_ entry: ConfiguredProvider) -> ConfiguredProvider? {
        guard routePolicy(for: entry) == .localOnly else { return entry }
        guard entry.type == .openAICompatible, entry.secretRef == nil,
              let server = entry.options["localServer"], ["ollama", "lmstudio"].contains(server),
              Self.acceptsLocalTextModelID(entry.model),
              entry.options["httpReferer"] == nil, entry.options["xTitle"] == nil,
              let base = entry.baseURL, let url = Self.numericLoopback(base) else { return nil }
        var copy = entry
        copy.baseURL = url
        return copy
    }

    /// Explicit cloud aliases and conventional embedding-only IDs cannot be used as local conversation models.
    /// A model name is not evidence that the server runs locally: its operator may forward any request.
    static func acceptsLocalTextModelID(_ raw: String) -> Bool {
        guard !raw.isEmpty, !raw.contains(where: \.isWhitespace),
              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let name = raw.lowercased().split(separator: "/").last else { return false }
        let components = name.split(separator: ":", omittingEmptySubsequences: false)
        guard !containsExplicitCloudComponent(components),
              let base = components.first, !base.isEmpty else { return false }
        let embeddingFamilies = ["text-embedding", "nomic-embed-text", "mxbai-embed-large"]
        return !embeddingFamilies.contains { base == $0 || base.hasPrefix($0 + "-") }
    }

    /// A local-looking endpoint does not authorize an explicitly cloud-labelled
    /// model. Share the same literal alias test with the classic explicit CLI.
    /// A server may still forward arbitrary model IDs; this is not offline proof.
    public static func isExplicitCloudModelAlias(_ raw: String) -> Bool {
        guard let name = raw.lowercased().split(separator: "/").last else { return false }
        return containsExplicitCloudComponent(name.split(separator: ":", omittingEmptySubsequences: false))
    }

    private static func containsExplicitCloudComponent(_ components: [Substring]) -> Bool {
        // Catch `:cloud`, `:8b-cloud` and `-cloud:latest`, without banning unrelated names containing 'cloud'.
        components.contains { $0 == "cloud" || $0.hasSuffix("-cloud") }
    }

    /// A normalized marker from a catalog's explicit remote-host/model declaration.
    static let remoteCatalogHint = "requires_remote_server"

    /// Production transport for a caller with an explicitly local endpoint, including the classic CLI.
    /// No ordinary URLSession fallback, and requests must match the canonical numeric origin.
    public static func strictLoopbackTransport(for origin: URL) throws -> any HTTPTransport {
        guard let numeric = numericLoopback(origin) else {
            throw LumiereError.invalidInput("A local model requires a verified loopback endpoint")
        }
        return LoopbackModelTransport(base: URLSessionTransport.forLoopbackModels(), origin: numeric)
    }

    public static func numericLoopback(_ url: URL) -> URL? {
        guard ConfigurationValidator.validateBaseURL(url, for: .openAICompatible) == nil,
              let normalized = ConfigurationValidator.normalizeBaseURL(url),
              var parts = URLComponents(url: normalized, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(), ConfigurationValidator.isLoopbackHost(host) else { return nil }
        // Never ask a DNS resolver to interpret a local-only name. For HTTPS
        // the certificate must be valid for the numeric address too.
        if host == "localhost" || host == "localhost." { parts.host = "127.0.0.1" }
        return parts.url
    }
}

/// Enforce the selected origin at the final send boundary, including retries.
/// The underlying production URLSession refuses all redirects before
/// the next hop; no speculative warm-ups are needed for a local model.
struct LoopbackModelTransport: HTTPTransport {
    let base: any HTTPTransport
    let origin: URL

    private func allows(_ request: HTTPRequest) -> Bool {
        guard let declared = SessionProviderPolicy.numericLoopback(origin),
              let a = URLComponents(url: declared, resolvingAgainstBaseURL: false),
              let b = URLComponents(url: request.url, resolvingAgainstBaseURL: false),
              let host = b.host?.lowercased(), ["127.0.0.1", "::1", "[::1]"].contains(host),
              b.user == nil, b.password == nil, b.query == nil, b.fragment == nil,
              a.scheme?.lowercased() == b.scheme?.lowercased(), a.host?.lowercased() == host,
              (a.port ?? (a.scheme == "https" ? 443 : 80)) == (b.port ?? (b.scheme == "https" ? 443 : 80)) else { return false }
        let privateHeaders: Set<String> = ["authorization", "proxy-authorization", "cookie", "x-api-key"]
        return !request.headers.keys.contains { privateHeaders.contains($0.lowercased()) }
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard allows(request) else { throw LumiereError.invalidInput("Request outside the local model origin") }
        return try await base.send(request)
    }

    func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        guard allows(request) else {
            return AsyncThrowingStream { $0.finish(throwing: LumiereError.invalidInput("Request outside the local model origin")) }
        }
        return base.stream(request)
    }
}

public extension ProvidersConfiguration {
    /// The Windows settings surface selects one text destination. Snapshot before
    /// reading credentials, constructing providers or scheduling warm-ups. A
    /// rejected, unavailable or disabled-by-policy choice must not turn a second
    /// saved account into an implicit (possibly paid) text or image destination.
    func desktopTextSelection() -> ProvidersConfiguration {
        var copy = self
        var sawSelection = false
        for index in copy.providers.indices where copy.providers[index].enabled
            && copy.providers[index].effectiveKind == .generator {
            if sawSelection {
                copy.providers[index].enabled = false
            } else {
                sawSelection = true
            }
        }
        return copy
    }
}
