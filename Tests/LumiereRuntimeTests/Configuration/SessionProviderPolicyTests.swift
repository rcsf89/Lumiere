import Foundation
import Testing
@testable import LumiereRuntime
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereTestSupport

@Suite("Local-only model sessions")
struct SessionProviderPolicyTests {
    @Test func missingPolicyUsesPlatformConsentAndExplicitPolicyRoundTripsStrictly() throws {
        let legacy = Data(#"{"version":1,"providers":[]}"#.utf8)
        let encoded = try JSONEncoder().encode(ProvidersConfiguration(sessionProviderPolicy: .configured))
        #if os(Windows)
        #expect(try ConfigurationStore.decode(legacy).sessionProviderPolicy == .localOnly)
        #expect(String(decoding: encoded, as: UTF8.self).contains("sessionProviderPolicy"))
        #expect(try ConfigurationStore.decode(encoded).sessionProviderPolicy == .configured)
        #else
        #expect(try ConfigurationStore.decode(legacy).sessionProviderPolicy == .configured)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("sessionProviderPolicy"))
        #endif
        let local = ProvidersConfiguration(providers: [.ollama(enabled: true)], sessionProviderPolicy: .localOnly)
        #expect(try ConfigurationStore.decode(JSONEncoder().encode(local)) == local)
        for invalid in ["null", #""typo""#] {
            let json = "{\"version\":1,\"providers\":[],\"sessionProviderPolicy\":" + invalid + "}"
            #expect((try? ConfigurationStore.decode(Data(json.utf8))) == nil)
        }
    }

    @Test func selectsOnlyExplicitLocalServersAndNumericLoopback() throws {
        let policy = SessionProviderPolicy.localOnly
        let valid = ConfiguredProvider.ollama(enabled: true)
        #expect(policy.select(valid)?.baseURL?.absoluteString == "http://127.0.0.1:11434/v1")
        let ipv6 = try #require(URL(string: "http://[::1]:11434/v1"))
        #expect(policy.select(.ollama(baseURL: ipv6, enabled: true)) != nil)
        for text in ["https://service.example/v1", "http://192.168.0.5/v1",
                     "http://localhost.example/v1", "http://name@127.0.0.1/v1",
                     "http://127.0.0.1/v1?query=x", "http://127.0.0.1/v1#x"] {
            let url = try #require(URL(string: text))
            #expect(policy.select(.ollama(baseURL: url, enabled: true)) == nil)
        }
        var modified = valid
        modified.options = [:]
        #expect(policy.select(modified) == nil)
        modified = valid
        modified.secretRef = SecretRef(name: "provider.openai.apiKey")
        #expect(policy.select(modified) == nil)
        #expect(policy.select(.ollama(model: "remote:cloud", enabled: true)) == nil)
        #expect(policy.select(.ollama(model: "remote-cloud", enabled: true)) == nil)
        #expect(policy.select(.ollama(model: "remote-cloud:latest", enabled: true)) == nil)
        #expect(policy.select(.ollama(model: "namespace/model:8b-cloud", enabled: true)) == nil)
        #expect(policy.select(.lmStudio(model: "text-embedding-local", enabled: true)) == nil)
        #expect(policy.select(.ollama(model: "nomic-embed-text:latest", enabled: true)) == nil)
        #expect(policy.select(.ollama(model: "cloudy-instruct:latest", enabled: true)) != nil)
        #expect(policy.select(.lmStudio(model: "conversation-with-embeddings", enabled: true)) != nil)
        #expect(policy.select(.openAI()) == nil)
        let claude = ConfiguredProvider.claudeCodeSubscription()
        #expect(policy.select(claude) == nil)
        #expect(SessionProviderPolicy.configured.select(claude) == claude)
        #expect(SessionProviderPolicy.configured.select(.openAI()) == .openAI())
    }

    #if os(Windows)
    @Test func aNamedLocalPresetStaysLocalInMixedMode() throws {
        let local = ConfiguredProvider.ollama(enabled: true)
        #expect(SessionProviderPolicy.configured.routePolicy(for: local) == .localOnly)
        let host = try #require(URL(string: "https://service.example/v1"))
        #expect(SessionProviderPolicy.configured.select(.ollama(baseURL: host, enabled: true)) == nil)
        #expect(SessionProviderPolicy.configured.routePolicy(for: .openAI()) == .configured)
    }
    #endif

    @Test func cloudNotRegisteredEvenWhenAllLocalModelsAreDown() async throws {
        let remote = MockHTTPTransport()
        let local = MockHTTPTransport()
        for port in [11434, 1234] {
            let url = try #require(URL(string: "http://127.0.0.1:\(port)/v1/chat/completions"))
            local.addRoute(MockHTTPRoute(url: url, error: .network("test: model offline")))
        }
        let config = ProvidersConfiguration(providers: [
            .openAI(), .openAISpeechToText(enabled: true), .ollama(enabled: true),
            .lmStudio(enabled: true, supportsVision: true),
        ], sessionProviderPolicy: .localOnly)
        let factory = ProviderFactory(secretStore: InMemorySecretStore(), transport: remote, localTransport: local)
        let result = await factory.build(configuration: config)
        #expect(result.issues.isEmpty)
        #expect(result.registeredIDs.map(\.rawValue) == ["ollama", "lmstudio"])
        #expect(result.skippedByPolicyIDs.map(\.rawValue) == ["openai", "openai-stt"])
        let vision = await result.registry.generatorProviders(requiring: [.imageInput])
        #expect(vision.map { $0.id.rawValue } == ["lmstudio"])
        let candidates = await result.registry.generatorProviders(requiring: [.textGeneration])
        let generator = try #require(GeneratorFallback.make(candidates))
        await generator.warmUp()
        #expect(local.recordedRequests().isEmpty)
        let request = GenerationRequest(messages: [ChatMessage(role: .user, content: [.text("Teste")])])
        do {
            for try await _ in generator.generate(request) {}
            Issue.record("Both simulated local models are offline")
        } catch { }
        #expect(Set(local.recordedRequests().compactMap { $0.url.port }) == Set([11434, 1234]))
        #expect(remote.recordedRequests().isEmpty)
        let none = await factory.build(configuration: ProvidersConfiguration(providers: [.openAI()], sessionProviderPolicy: .localOnly))
        #expect(none.registeredIDs.isEmpty)
        #expect(none.issues.isEmpty)
    }

    @Test func finalTransportRefusesChangesOfOriginAndCredentialsBeforeIO() async throws {
        let origin = try #require(URL(string: "http://127.0.0.1:11434/v1"))
        let local = MockHTTPTransport()
        let transport = LoopbackModelTransport(base: local, origin: origin)
        let endpoint = origin.appendingPathComponent("chat/completions")
        local.addResponse(HTTPResponse(statusCode: 200), for: endpoint)
        let answer = try await transport.send(HTTPRequest(url: endpoint))
        #expect(answer.statusCode == 200)
        for request in [
            HTTPRequest(url: try #require(URL(string: "https://service.example/v1"))),
            HTTPRequest(url: try #require(URL(string: "http://127.0.0.1:1234/v1"))),
            HTTPRequest(url: try #require(URL(string: "http://localhost:11434/v1"))),
            HTTPRequest(url: endpoint, headers: ["Authorization":"Bearer dummy"]),
        ] {
            do {
                _ = try await transport.send(request)
                Issue.record("Out-of-scope request reached transport")
            } catch {}
            do {
                for try await _ in transport.stream(request) {}
                Issue.record("Out-of-scope stream reached transport")
            } catch {}
        }
        #expect(local.recordedRequests().count == 1)
    }
}
