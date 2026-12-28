import Foundation
import LumiereCore
import LumiereProviders

/// Persisted outcome of the last real connection check of ONE provider.
/// Holds only the provider id and a closed status code (see
/// `OnboardingStateValidator.allowedConnectionTestCodes`): no free text, no secrets.
public struct ProviderConnectionRecord: Hashable, Codable, Sendable {
    public enum Outcome: String, Hashable, Codable, Sendable {
        case passed
        case failed
    }

    public var providerID: ProviderID
    public var outcome: Outcome
    public var code: String

    public init(providerID: ProviderID, outcome: Outcome, code: String) {
        self.providerID = providerID
        self.outcome = outcome
        self.code = code
    }

    static let allowedKeys: Set<String> = ["providerID", "outcome", "code"]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case providerID, outcome, code
    }

    public init(from decoder: any Decoder) throws {
        try StrictDecoding.rejectUnknownKeys(in: decoder, allowed: CodingKeys.allCases.map(\.rawValue), path: "$.providerConnectionRecords[]")
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.providerID = try container.decode(ProviderID.self, forKey: .providerID)
        self.outcome = try container.decode(Outcome.self, forKey: .outcome)
        self.code = try container.decode(String.self, forKey: .code)
    }
}

/// What the UI should say about a provider's connection, replacing the old "Configured"
/// badge (which only meant "a key was saved"). Three honest states:
/// - `keySaved`: nothing was tested yet (or the key/settings changed since the last test);
/// - `verified`: the last real test succeeded;
/// - `failed`: the last real test failed (`detailPtBR` says why, from a closed code).
public struct ProviderConnectionStatus: Hashable, Sendable {
    public enum State: String, Hashable, Sendable {
        case keySaved
        case verified
        case failed
    }

    public var providerID: ProviderID
    public var state: State
    /// Closed status code of the last test (`nil` for `.keySaved`).
    public var code: String?

    public init(providerID: ProviderID, state: State, code: String? = nil) {
        self.providerID = providerID
        self.state = state
        self.code = code
    }

    /// Short badge text in the person's language.
    public var labelPtBR: String {
        switch state {
        case .keySaved: return interfaceAppText("Chave salva", "Key saved")
        case .verified: return interfaceAppText("Testado e funcionando", "Tested and working")
        case .failed: return interfaceAppText("Falhou no último teste", "Failed the last test")
        }
    }

    /// Optional one-line explanation (tooltip/subtitle) derived from the closed code.
    public var detailPtBR: String? {
        switch state {
        case .keySaved:
            return interfaceAppText("A chave está guardada, mas ainda não foi testada.", "The key is saved but hasn't been tested yet.")
        case .verified:
            switch code {
            case "paid_call_ok": return interfaceAppText("Funcionou numa chamada real.", "It worked in a real call.")
            case "local_only": return interfaceAppText("Roda no próprio Mac.", "Runs on your Mac.")
            default: return interfaceAppText("A conexão respondeu.", "The connection responded.")
            }
        case .failed:
            switch code {
            case "rejected_key": return interfaceAppText("O provedor recusou a chave.", "The provider rejected the key.")
            case "insufficient_balance": return interfaceAppText("Sem saldo no provedor.", "No balance with the provider.")
            case "request_rejected": return interfaceAppText("O provedor recusou o pedido de teste.", "The provider rejected the test request.")
            case "rate_limited": return interfaceAppText("O provedor pediu para esperar. Tente de novo.", "The provider asked to wait. Try again.")
            case "server_error": return interfaceAppText("O servidor do provedor falhou. Tente de novo.", "The provider's server failed. Try again.")
            case "timeout": return interfaceAppText("O provedor demorou demais para responder.", "The provider took too long to respond.")
            case "unreachable": return interfaceAppText("Não foi possível falar com o servidor.", "Couldn't reach the server.")
            case "endpoint_not_found": return interfaceAppText("O endereço do provedor não foi encontrado.", "The provider's address wasn't found.")
            case "invalid_configuration": return interfaceAppText("A configuração do provedor está inválida.", "The provider's settings are invalid.")
            case "missing_secret": return interfaceAppText("Falta a chave.", "The key is missing.")
            default: return interfaceAppText("O teste não passou.", "The test didn't pass.")
            }
        }
    }
}

public extension ProviderConnectionStatus {
    /// Badge text for `entry`. For the ChatGPT plan it names the account instead of a key;
    /// `account` comes from `ChatGPTSession.account()`. When signed out (including after a 401
    /// or `invalid_grant`), it asks the person to sign in again instead of claiming "Connected".
    /// Other providers keep `labelPtBR`.
    func labelPtBR(for entry: ConfiguredProvider, account: ChatGPTAccountState) -> String {
        guard entry.type == .chatGPTSubscription else { return labelPtBR }
        if case .signedOut = account { return interfaceAppText("Entre com o ChatGPT", "Sign In with ChatGPT") }
        guard state != .failed else { return labelPtBR }
        if case let .connected(email) = account {
            return email.map { interfaceAppText(#"Conectado como \($0)"#, #"Connected as \($0)"#, arguments: [#"\($0)"#: $0]) } ?? interfaceAppText("Conectado ao ChatGPT", "Connected to ChatGPT")
        }
        return labelPtBR
    }

    /// Tooltip text for `entry`, with the same substitution.
    func detailPtBR(for entry: ConfiguredProvider) -> String? {
        guard entry.type == .chatGPTSubscription else { return detailPtBR }
        switch (state, code) {
        case (.keySaved, _): return interfaceAppText("Login feito, mas a conexão ainda não foi testada.", "You're signed in, but the connection hasn't been tested yet.")
        case (.failed, "rejected_key"): return ChatGPTSubscriptionSupport.displayMessage(.signInRequired)
        case (.failed, "missing_secret"): return ChatGPTSubscriptionSupport.signInMessagePtBR
        case (.failed, "request_rejected"):
            return interfaceAppText("O ChatGPT recusou o pedido. Confira o modelo, o seu plano e a região.", "ChatGPT rejected the request. Check the model, your plan, and your region.")
        case (.failed, "rate_limited"): return ChatGPTSubscriptionSupport.displayMessage(.usageLimitReached)
        default: return detailPtBR
        }
    }
}
