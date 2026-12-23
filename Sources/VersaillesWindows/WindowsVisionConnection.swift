import Foundation
import VersaillesCore
import VersaillesProviders
import VersaillesRuntime

/// Explicit classic CLI selection, separate from the desktop session's saved provider policy.
public struct WindowsVisionConnection {
    public let endpoint: URL
    public let model: String
    public let key: Secret?
    public let isLoopback: Bool

    public init(endpoint rawEndpoint: String?, model rawModel: String?, keyVariable: String?,
                readKey: (String) -> String?) throws {
        guard let rawEndpoint, let endpoint = URL(string: rawEndpoint),
              ConfigurationValidator.validateBaseURL(endpoint, for: .openAICompatible) == nil,
              let host = endpoint.host?.lowercased() else {
            // Never echo URLs or keys on invalid input.
            throw VersaillesError.invalidInput("Pass --base-url explicitly (HTTPS, or HTTP on loopback).")
        }
        guard let model = rawModel?.trimmingCharacters(in: .whitespacesAndNewlines),
              !model.isEmpty, !model.hasPrefix("--") else {
            throw VersaillesError.invalidInput("Pass --model explicitly.")
        }
        if let local = SessionProviderPolicy.numericLoopback(endpoint) {
            // A hosted credential must never reach a local server accidentally. Reject before
            // consulting even the explicitly named environment variable.
            guard keyVariable == nil else {
                throw VersaillesError.invalidInput("Local CLI models do not accept --api-key-env.")
            }
            guard !model.lowercased().hasSuffix(":cloud"), !model.lowercased().hasSuffix("-cloud") else {
                throw VersaillesError.invalidInput("Select a local model, not a hosted model alias.")
            }
            self.endpoint = local
            self.key = nil
            isLoopback = true
        } else {
            // A local-looking but unsupported numeric/name alias is not permission to become a remote
            // request with credentials. Ordinary explicitly selected remote HTTPS hosts are unchanged.
            guard !Self.ambiguousLocalAddress(host), endpoint.scheme?.lowercased() == "https" else {
                throw VersaillesError.invalidInput("Use localhost, 127.0.0.1 or ::1 for a local model, or an explicit remote HTTPS destination.")
            }
            guard let keyVariable, !keyVariable.isEmpty, !keyVariable.hasPrefix("--") else {
                throw VersaillesError.invalidInput("A remote endpoint requires an explicit --api-key-env NAME.")
            }
            guard let value = readKey(keyVariable), !value.isEmpty else {
                throw VersaillesError.invalidInput("The explicitly selected key variable is empty or unavailable.")
            }
            self.endpoint = endpoint
            self.key = Secret(value)
            isLoopback = false
        }
        self.model = model
    }

    /// Reject alternate numeric loopback spellings rather than routing them through a credentialed
    /// HTTPS branch. This is a conservative syntax check, not a DNS or system-wide network firewall.
    private static func ambiguousLocalAddress(_ host: String) -> Bool {
        let address = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let unqualified = address.hasSuffix(".") ? String(address.dropLast()) : address
        if unqualified == "localhost" || unqualified.hasSuffix(".localhost") ||
            unqualified.hasPrefix("0.") || unqualified.hasPrefix("127.") { return true }
        if unqualified.contains(":") {
            // A zero-prefix IPv6 alias can be an alternate loopback or IPv4-mapped address.
            // Nonzero-prefix explicitly selected remote IPv6 destinations are unchanged.
            if unqualified.hasPrefix("::") { return true }
            return unqualified.split(separator: ":").first.flatMap { UInt16($0, radix: 16) } == 0
        }
        let parts = unqualified.split(separator: ".", omittingEmptySubsequences: false)
        let numericLike = parts.allSatisfy { part in
            !part.isEmpty && (part.utf8.allSatisfy { (48...57).contains($0) } ||
                              part.lowercased().hasPrefix("0x"))
        }
        if numericLike {
            // Non-canonical decimal, octal, hexadecimal, or shortened IPv4 addresses
            // may designate loopback on a network stack.
            guard parts.count == 4, address == unqualified else { return true }
            return parts.contains { part in
                guard let octet = UInt8(part), String(octet) == String(part) else { return true }
                return false
            }
        }
        return false
    }

    public func makeGenerator() throws -> OpenAICompatibleGenerator {
        let config = OpenAICompatibleGenerator.Configuration(baseURL: endpoint, model: model,
                                                              apiKey: key, lockModel: isLoopback)
        if isLoopback {
            return OpenAICompatibleGenerator(configuration: config,
                transport: try SessionProviderPolicy.strictLoopbackTransport(for: endpoint))
        }
        return OpenAICompatibleGenerator(configuration: config)
    }
}
