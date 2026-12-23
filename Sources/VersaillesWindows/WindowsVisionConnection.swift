import Foundation
import VersaillesCore
import VersaillesRuntime

/// Explicit classic CLI selection, separate from the desktop session's saved provider policy.
public struct WindowsVisionConnection {
    public let endpoint: URL
    public let model: String
    public let key: Secret?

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
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        if let keyVariable {
            guard !keyVariable.isEmpty, !keyVariable.hasPrefix("--"),
                  let value = readKey(keyVariable), !value.isEmpty else {
                throw VersaillesError.invalidInput("The explicitly selected key variable is empty or unavailable.")
            }
            key = Secret(value)
        } else {
            guard local else {
                throw VersaillesError.invalidInput("A remote endpoint requires an explicit --api-key-env NAME.")
            }
            key = nil
        }
        self.endpoint = endpoint
        self.model = model
    }
}
