import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import LumiereRuntime
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereTestSupport

/// "Listar modelos" for every provider type and preset, against bodies shaped like
/// each provider's official documentation (OpenAI, Anthropic, Gemini, OpenRouter,
/// Ollama, LM Studio, QuebraGalho).
@Suite struct ModelListingTests {
    // MARK: - Helpers

    private func tester(
        for entry: ConfiguredProvider,
        key: String? = "test-key-1234567890",
        transport: any HTTPTransport
    ) async throws -> ProviderConnectionTester {
        let secrets = InMemorySecretStore()
        if let key, let ref = entry.secretRef {
            try await secrets.setSecret(Secret(key), for: ref)
        }
        return ProviderConnectionTester(secretStore: secrets, transport: transport)
    }

    private func json(_ text: String) -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: Data(text.utf8))
    }

    private func loaded(_ result: ModelListResult, sourceLocation: SourceLocation = #_sourceLocation) -> [ProviderModelInfo] {
        guard case let .loaded(models) = result else {
            Issue.record("Expected loaded models, got \(result)", sourceLocation: sourceLocation)
            return []
        }
        return models
    }

    private func unavailable(_ result: ModelListResult, sourceLocation: SourceLocation = #_sourceLocation) -> ProviderConnectionReport? {
        guard case let .unavailable(report) = result else {
            Issue.record("Expected unavailable, got \(result)", sourceLocation: sourceLocation)
            return nil
        }
        return report
    }

    private func query(_ request: HTTPRequest) -> [String: String] {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Anthropic (GET /v1/models, x-api-key + anthropic-version, after_id pagination)

    @Test func anthropicFollowsAfterIDPaginationAndReadsNestedCapabilities() async throws {
        let page1 = """
        {"data":[
          {"type":"model","id":"claude-sonnet-5-5","display_name":"Claude Sonnet 5.5","created_at":"2026-06-01T00:00:00Z",
           "max_input_tokens":1000000,"max_tokens":64000,
           "capabilities":{"image_input":{"supported":true},"batch":{"supported":true},"citations":{"supported":false}}},
          {"type":"model","id":"claude-haiku-5-5","display_name":"Claude Haiku 5.5","created_at":"2026-05-01T00:00:00Z"}
        ],"has_more":true,"first_id":"claude-sonnet-5-5","last_id":"claude-haiku-5-5"}
        """
        let page2 = """
        {"data":[
          {"type":"model","id":"claude-opus-5-5","display_name":"Claude Opus 5.5","created_at":"2026-04-01T00:00:00Z"},
          {"type":"model","id":"claude-haiku-5-5","display_name":"Claude Haiku 5.5","created_at":"2026-05-01T00:00:00Z"}
        ],"has_more":false,"first_id":"claude-opus-5-5","last_id":"claude-haiku-5-5"}
        """
        let transport = StubTransport { [self] request in
            query(request)["after_id"] == nil ? json(page1) : json(page2)
        }
        let entry = ConfiguredProvider.anthropic()
        let result = try await tester(for: entry, transport: transport).listModels(for: entry)
        let models = loaded(result)
        // Sorted by id, duplicate `claude-haiku-5-5` dropped.
        #expect(models.map(\.id) == ["claude-haiku-5-5", "claude-opus-5-5", "claude-sonnet-5-5"])
        let sonnet = try #require(models.last)
        #expect(sonnet.displayName == "Claude Sonnet 5.5")
        #expect(sonnet.contextWindowTokens == 1_000_000)
        #expect(sonnet.supportsImageInput)
        #expect(sonnet.kind == nil)

        let requests = transport.recordedRequests()
        #expect(requests.count == 2)
        #expect(requests[0].url.path == "/v1/models")
        #expect(query(requests[0])["limit"] == "1000")
        #expect(query(requests[0])["after_id"] == nil)
        #expect(query(requests[1])["after_id"] == "claude-haiku-5-5")
        for request in requests {
            #expect(request.method == "GET")
            #expect(request.headers["x-api-key"] == "test-key-1234567890")
            #expect(request.headers["anthropic-version"] == AnthropicGenerator.defaultAPIVersion)
            #expect(request.headers["Authorization"] == nil)
        }
    }

    @Test func anthropicStopsWhenLastIDRepeatsOrHasMoreIsMissing() async throws {
        // Misbehaving server: always says has_more with the same cursor.
        let loop = """
        {"data":[{"type":"model","id":"claude-a"}],"has_more":true,"last_id":"claude-a"}
        """
        let transport = StubTransport { [self] _ in json(loop) }
        let entry = ConfiguredProvider.anthropic()
        let models = loaded(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(models.map(\.id) == ["claude-a"])
        #expect(transport.recordedRequests().count == 2)
    }

    @Test func laterPageFailureKeepsWhatWasAlreadyLoaded() async throws {
        let page1 = """
        {"data":[{"type":"model","id":"claude-a"}],"has_more":true,"last_id":"claude-a"}
        """
        let transport = StubTransport { [self] request in
            query(request)["after_id"] == nil ? json(page1) : HTTPResponse(statusCode: 500)
        }
        let entry = ConfiguredProvider.anthropic()
        let models = loaded(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(models.map(\.id) == ["claude-a"])
    }

    // MARK: - Gemini (GET /v1beta/models, models/ prefix, pageToken, supportedGenerationMethods)

    @Test func geminiPaginatesStripsPrefixAndKeepsOnlyTextGenerators() async throws {
        let page1 = """
        {"models":[
          {"name":"models/gemini-3.5-flash","version":"3.5","displayName":"Gemini 3.5 Flash","inputTokenLimit":1048576,
           "outputTokenLimit":65536,"supportedGenerationMethods":["generateContent","countTokens"]},
          {"name":"models/text-embedding-5","displayName":"Text Embedding 5","supportedGenerationMethods":["embedContent"]},
          {"name":"models/imagen-5.0-generate","displayName":"Imagen 5","supportedGenerationMethods":["predict"]}
        ],"nextPageToken":"PAGE2TOKEN"}
        """
        let page2 = """
        {"models":[
          {"name":"models/gemini-3.5-pro","displayName":"Gemini 3.5 Pro","inputTokenLimit":2097152,
           "supportedGenerationMethods":["generateContent"]},
          {"name":"models/gemini-3.5-flash","displayName":"Gemini 3.5 Flash","supportedGenerationMethods":["generateContent"]},
          {"name":"models/aqa","displayName":"AQA","supportedGenerationMethods":["generateAnswer"]}
        ]}
        """
        let transport = StubTransport { [self] request in
            query(request)["pageToken"] == nil ? json(page1) : json(page2)
        }
        let entry = ConfiguredProvider.gemini()
        let models = loaded(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(models.map(\.id) == ["gemini-3.5-flash", "gemini-3.5-pro"])
        #expect(models.first?.displayName == "Gemini 3.5 Flash")
        #expect(models.first?.contextWindowTokens == 1_048_576)
        #expect(models.allSatisfy { !$0.id.hasPrefix("models/") })

        let requests = transport.recordedRequests()
        #expect(requests.count == 2)
        #expect(requests[0].url.path == "/v1beta/models")
        #expect(query(requests[0])["pageSize"] == "1000")
        #expect(query(requests[1])["pageToken"] == "PAGE2TOKEN")
        for request in requests {
            #expect(request.headers["x-goog-api-key"] == "test-key-1234567890")
            #expect(!request.url.absoluteString.contains("test-key"))
        }
    }

    @Test func geminiDropsModelsWithoutMethodsWhenTheListDeclaresThem() {
        // Real list: gemini-live-*/genie-* have no supportedGenerationMethods and are not text generators.
        let body = Data("""
        {"models":[{"name":"models/gemini-3.5-flash","supportedGenerationMethods":["generateContent"]},
                   {"name":"models/gemini-live-1"},{"name":"models/genie-4"},
                   {"name":"models/embed","supportedGenerationMethods":["embedContent"]},
                   {"name":"models/gemini-3.5-live","supportedGenerationMethods":["bidiGenerateContent","countTokens"]}]}
        """.utf8)
        let page = ProviderConnectionTester.parseModelPage(from: body, type: .gemini)
        #expect(page?.models.map(\.id) == ["gemini-3.5-flash"])
        #expect(page?.nextCursor == nil)
    }

    @Test func geminiShapedProxyThatNeverDeclaresMethodsIsNotFiltered() {
        let body = Data("{\"models\":[{\"name\":\"models/proxy-a\"},{\"name\":\"models/proxy-b\"}]}".utf8)
        let page = ProviderConnectionTester.parseModelPage(from: body, type: .gemini)
        #expect(page?.models.map(\.id) == ["proxy-a", "proxy-b"])
    }

    @Test func geminiDecisionPresetHasNoAutomaticList() async throws {
        let transport = StubTransport { _ in HTTPResponse(statusCode: 200) }
        let entry = ConfiguredProvider.geminiDecision()
        let report = unavailable(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(report?.messagePtBR.isEmpty == false)
        #expect(transport.recordedRequests().isEmpty)
    }

    // MARK: - OpenAI and OpenAI-compatible (GET /v1/models, Bearer, no pagination)

    @Test func openAIListsWithBearerAndDocumentedShape() async throws {
        let body = """
        {"object":"list","data":[
          {"id":"gpt-6","object":"model","created":1790000000,"owned_by":"system"},
          {"id":"gpt-4o-mini-transcribe","object":"model","created":1740000000,"owned_by":"system"},
          {"id":"gpt-6","object":"model","created":1790000000,"owned_by":"system"}
        ]}
        """
        let transport = StubTransport { [self] _ in json(body) }
        let entry = ConfiguredProvider.openAI()
        let models = loaded(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(models.map(\.id) == ["gpt-4o-mini-transcribe", "gpt-6"])
        let request = try #require(transport.recordedRequests().first)
        #expect(request.url.absoluteString == "https://api.openai.com/v1/models")
        #expect(request.headers["Authorization"] == "Bearer test-key-1234567890")
        #expect(transport.recordedRequests().count == 1)
    }

    @Test func openAISpeechPresetsListThroughV1Models() async throws {
        let body = """
        {"object":"list","data":[{"id":"whisper-1","object":"model","owned_by":"openai-internal"},{"id":"tts-1","object":"model"}]}
        """
        for entry in [ConfiguredProvider.openAISpeechToText(), ConfiguredProvider.openAITextToSpeech()] {
            let transport = StubTransport { [self] _ in json(body) }
            let models = loaded(try await tester(for: entry, transport: transport).listModels(for: entry))
            #expect(models.map(\.id) == ["tts-1", "whisper-1"], "preset \(entry.id.rawValue)")
            #expect(transport.recordedRequests().first?.url.absoluteString == "https://api.openai.com/v1/models")
        }
    }

    @Test func openRouterListsWithoutAKey() async throws {
        let body = """
        {"data":[{"id":"openai/gpt-6","name":"OpenAI: GPT-6","context_length":400000,
          "architecture":{"modality":"text+image->text","input_modalities":["text","image"],"output_modalities":["text"]},
          "supported_parameters":["max_tokens","tools","tool_choice"]}],"total_count":1}
        """
        let transport = StubTransport { [self] _ in json(body) }
        let entry = ConfiguredProvider.openRouter()
        // No key stored: the catalog is public.
        let models = loaded(try await tester(for: entry, key: nil, transport: transport).listModels(for: entry))
        let model = try #require(models.first)
        #expect(model.id == "openai/gpt-6")
        #expect(model.displayName == "OpenAI: GPT-6")
        #expect(model.contextWindowTokens == 400_000)
        #expect(model.supportsImageInput)
        #expect(model.supportsTools)
        let request = try #require(transport.recordedRequests().first)
        #expect(request.url.absoluteString == "https://openrouter.ai/api/v1/models")
        #expect(request.headers["Authorization"] == nil)
    }

    @Test func otherPresetsStillRequireAKey() async throws {
        let transport = StubTransport { _ in HTTPResponse(statusCode: 200) }
        let entry = ConfiguredProvider.openAI()
        let report = unavailable(try await tester(for: entry, key: nil, transport: transport).listModels(for: entry))
        #expect(report?.failure == .missingSecret)
        #expect(transport.recordedRequests().isEmpty)
    }

    @Test func openRouterSizedBodyOf500ModelsOverARealSocket() async throws {
        var rows: [String] = []
        for index in 0..<500 {
            // Shuffled-looking ids, every 50th repeated, to exercise sort and dedupe at scale.
            let slot = (index * 37) % 500
            let id = "vendor-\(slot % 25)/model-\(String(format: "%03d", slot))"
            rows.append("""
            {"id":"\(id)","canonical_slug":"\(id)-20261201","name":"Vendor: Model \(slot)","created":1790000000,
             "description":"\(String(repeating: "x", count: 300))","context_length":\(8192 * (1 + slot % 8)),
             "architecture":{"modality":"text->text","input_modalities":["text"],"output_modalities":["text"]},
             "pricing":{"prompt":"0.000001","completion":"0.000002"},
             "supported_parameters":["max_tokens","temperature","tools"]}
            """)
        }
        rows.append(rows[0])
        let body = "{\"data\":[\(rows.joined(separator: ","))],\"total_count\":500}"
        #expect(body.utf8.count > 250_000)
        let server = try LocalHTTPServer { _ in LocalHTTPServer.StubResponse(status: 200, body: body) }
        defer { server.stop() }
        let entry = ConfiguredProvider.openAICompatible(
            id: ProviderID(rawValue: "openrouter-sized"), displayName: "OpenRouter-like", baseURL: server.baseURL,
            model: "vendor-0/model-000", secretRef: nil, priority: 1
        )
        let models = loaded(try await tester(for: entry, key: nil, transport: URLSessionTransport()).listModels(for: entry))
        #expect(models.count == 500)
        let ids: [String] = models.map { $0.id }
        #expect(ids == ids.sorted { $0.lowercased() < $1.lowercased() })
        #expect(Set(ids).count == 500)
        #expect(models.allSatisfy { $0.supportsTools })
    }

    // MARK: - Ollama and LM Studio (local, no key)

    @Test func ollamaListsThroughOpenAICompatibleRoute() async throws {
        let server = try LocalHTTPServer { path in
            path == "/v1/models"
                ? LocalHTTPServer.StubResponse(status: 200, body: """
                {"object":"list","data":[{"id":"llama4:latest","object":"model","created":1790000000,"owned_by":"library"},
                 {"id":"qwen3:8b","object":"model","owned_by":"library"}]}
                """)
                : LocalHTTPServer.StubResponse(status: 404, body: "not found")
        }
        defer { server.stop() }
        let entry = ConfiguredProvider.ollama(baseURL: server.baseURL)
        let models = loaded(try await tester(for: entry, key: nil, transport: URLSessionTransport()).listModels(for: entry))
        #expect(models.map(\.id) == ["llama4:latest", "qwen3:8b"])
    }

    @Test func ollamaFallsBackToNativeTagsWhenV1ModelsIsMissing() async throws {
        let tags = """
        {"models":[
          {"name":"qwen3:8b","model":"qwen3:8b","modified_at":"2026-12-01T10:00:00Z","size":5200000000,"digest":"abc",
           "details":{"format":"gguf","family":"qwen3","parameter_size":"8B","quantization_level":"Q4_K_M"}},
          {"name":"llama4:latest","model":"llama4:latest","size":4700000000}
        ]}
        """
        let server = try LocalHTTPServer { path in
            path == "/api/tags"
                ? LocalHTTPServer.StubResponse(status: 200, body: tags)
                : LocalHTTPServer.StubResponse(status: 404, body: "404 page not found")
        }
        defer { server.stop() }
        let entry = ConfiguredProvider.ollama(baseURL: server.baseURL)
        let result = try await tester(for: entry, key: nil, transport: URLSessionTransport()).listModels(for: entry)
        guard case let .loaded(models) = result else {
            Issue.record("Expected loaded Ollama fallback, got \(result); \(server.diagnostics)")
            return
        }
        #expect(models.map(\.id) == ["llama4:latest", "qwen3:8b"])
        #expect(models.allSatisfy { $0.displayName == nil })
    }

    @Test func lmStudioListsOpenAIStyleLocally() async throws {
        let server = try LocalHTTPServer { _ in
            LocalHTTPServer.StubResponse(status: 200, body: """
            {"data":[{"id":"qwen3-8b-instruct","object":"model","owned_by":"organization_owner"},
                     {"id":"text-embedding-nomic-embed-text-v1.5","object":"model","owned_by":"organization_owner"}],
             "object":"list"}
            """)
        }
        defer { server.stop() }
        let entry = ConfiguredProvider.lmStudio(baseURL: server.baseURL)
        let models = loaded(try await tester(for: entry, key: nil, transport: URLSessionTransport()).listModels(for: entry))
        #expect(models.map(\.id) == ["qwen3-8b-instruct"])
    }

    @Test func localCatalogCanBeListedWithoutModelAndRejectsExplicitHostedAndEmbeddingEntries() async throws {
        let endpoint = try #require(URL(string: "http://127.0.0.1:11434/v1/models"))
        let transport = MockHTTPTransport()
        transport.addResponse(json("""
          {"data":[{"id":"local-chat"},{"id":"cloudy-instruct"},{"id":"remote-cloud:latest"},
                   {"id":"text-embedding-test"},{"id":"typed-embedding","type":"embedding"},
                   {"id":"ordinary-name","remote_host":"https://synthetic.invalid"},
                   {"id":"another-name","cloud":true}]}
          """), for: endpoint)
        var entry = ConfiguredProvider.ollama(model: "")
        let probe = try await tester(for: entry, key: nil, transport: transport)
        let models = loaded(await probe.listModels(for: entry))
        #expect(models.map(\.id) == ["cloudy-instruct", "local-chat"])

        // A plausible name with explicit remote metadata is not confirmed as usable text.
        entry.model = "ordinary-name"
        let report = await probe.test(entry)
        #expect(!report.isSuccess)
        #expect(report.failure == .invalidConfiguration)
        // Unconfigured text choice does not prevent listing, but never permits another origin.
        entry.baseURL = URL(string: "https://synthetic.invalid/v1")
        #expect(unavailable(await probe.listModels(for: entry))?.failure == .invalidConfiguration)
        let requests = transport.recordedRequests()
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.url == endpoint && $0.method == "GET" && $0.body == nil })
        #expect(requests.allSatisfy { $0.headers.keys.allSatisfy { $0.lowercased() != "authorization" } })
    }

    @Test func localCatalogPreservesNamespacesAndDoesNotTransferHostedMetadata() async throws {
        for entry in [ConfiguredProvider.ollama(model: "models/demo:latest"),
                      ConfiguredProvider.lmStudio(model: "models/demo:latest")] {
            let base = try #require(entry.baseURL)
            let endpoint = try #require(SessionProviderPolicy.numericLoopback(base)).appendingPathComponent("models")
            let transport = MockHTTPTransport()
            transport.addResponse(json("""
              {"data":[{"id":"models/demo:latest","object":"model"},
                       {"id":"demo:latest","remote_host":"https://synthetic.invalid"}]}
              """), for: endpoint)
            let probe = try await tester(for: entry, key: nil, transport: transport)
            let catalog = loaded(await probe.catalog(for: entry))
            #expect(catalog.map(\.id) == ["demo:latest", "models/demo:latest"])
            #expect(catalog.first?.capabilityHints.contains(SessionProviderPolicy.remoteCatalogHint) == true)
            #expect(catalog.last?.capabilityHints.contains(SessionProviderPolicy.remoteCatalogHint) == false)
            #expect(loaded(await probe.listModels(for: entry)).map(\.id) == ["models/demo:latest"])
            let correct = await probe.test(entry)
            #expect(correct.isSuccess)
            var other = entry
            other.model = "demo:latest"
            #expect(!(await probe.test(other)).isSuccess)
            #expect(transport.recordedRequests().count == 4)
            #expect(transport.recordedRequests().allSatisfy {
                $0.url == endpoint && $0.method == "GET" && $0.body == nil && $0.headers["Authorization"] == nil
            })
        }
    }

    @Test func nativeOllamaCatalogFallbackKeepsLiteralNamespaceAndDefaultTag() async throws {
        let v1 = try #require(URL(string: "http://127.0.0.1:11434/v1/models"))
        let native = try #require(URL(string: "http://127.0.0.1:11434/api/tags"))
        let transport = MockHTTPTransport()
        transport.addResponse(HTTPResponse(statusCode: 404), for: v1)
        transport.addResponse(json("""
          {"models":[{"name":"models/demo:latest","model":"models/demo:latest"},
                     {"name":"demo:latest","model":"demo:latest"}]}
          """), for: native)
        let entry = ConfiguredProvider.ollama(model: "models/demo")
        let probe = try await tester(for: entry, key: nil, transport: transport)
        let catalog = loaded(await probe.listModels(for: entry))
        #expect(catalog.map(\.id) == ["demo:latest", "models/demo:latest"])
        #expect(catalog.allSatisfy { $0.displayName == nil })
        let report = await probe.test(entry)
        #expect(report.isSuccess)
        #expect(report.checkedEndpoint == "/api/tags")
        #expect(report.httpStatus == 200)
        #expect(transport.recordedRequests().map(\.url) == [v1, native, v1, native])
    }

    @Test func renamedOllamaPresetRetainsNativeFallbackWithoutCredentials() async throws {
        let v1 = try #require(URL(string: "http://127.0.0.1:11434/v1/models"))
        let native = try #require(URL(string: "http://127.0.0.1:11434/api/tags"))
        var entry = ConfiguredProvider.ollama(model: "models/demo")
        entry.id = ProviderID(rawValue: "local-ollama-alias")
        let transport = MockHTTPTransport()
        transport.addResponse(HTTPResponse(statusCode: 404), for: v1)
        transport.addResponse(json(#"{"models":[{"name":"models/demo:latest"}]}"#), for: native)
        let probe = try await tester(for: entry, key: nil, transport: transport)
        #expect(loaded(await probe.listModels(for: entry)).map(\.id) == ["models/demo:latest"])
        let report = await probe.test(entry)
        #expect(report.isSuccess)
        #expect(report.checkedEndpoint == "/api/tags" && report.httpStatus == 200)
        let requests = transport.recordedRequests()
        #expect(requests.map(\.url) == [v1, native, v1, native])
        #expect(requests.allSatisfy {
            $0.method == "GET" && $0.body == nil &&
            !$0.headers.keys.contains { ["authorization", "proxy-authorization", "cookie", "x-api-key"].contains($0.lowercased()) }
        })

        let missing = MockHTTPTransport()
        missing.addResponse(HTTPResponse(statusCode: 404), for: v1)
        missing.addResponse(HTTPResponse(statusCode: 404), for: native)
        let missingProbe = try await tester(for: entry, key: nil, transport: missing)
        let missingReport = await missingProbe.test(entry)
        #expect(missingReport.failure == .endpointNotFound && missingReport.checkedEndpoint == "/api/tags")
        #expect(missing.recordedRequests().map(\.url) == [v1, native])
    }

    @Test func nativeOllamaFallbackDoesNotUseAliasAsServerKindOrRelaxLocalPolicy() async throws {
        let studioV1 = try #require(URL(string: "http://127.0.0.1:1234/v1/models"))
        let studioTags = try #require(URL(string: "http://127.0.0.1:1234/api/tags"))
        var studio = ConfiguredProvider.lmStudio(model: "local-chat")
        studio.id = ProviderID(rawValue: "ollama")
        let studioTransport = MockHTTPTransport()
        studioTransport.addResponse(HTTPResponse(statusCode: 404), for: studioV1)
        studioTransport.addResponse(json(#"{"models":[{"name":"local-chat"}]}"#), for: studioTags)
        let studioProbe = try await tester(for: studio, key: nil, transport: studioTransport)
        let studioReport = await studioProbe.test(studio)
        #expect(studioReport.failure == .endpointNotFound)
        #expect(studioTransport.recordedRequests().map(\.url) == [studioV1])

        var keyed = ConfiguredProvider.ollama(model: "local-chat")
        keyed.id = ProviderID(rawValue: "local-ollama-alias")
        keyed.secretRef = SecretRef(name: "fixture.local.key")
        var remote = ConfiguredProvider.ollama(model: "local-chat")
        remote.id = ProviderID(rawValue: "local-ollama-alias")
        remote.baseURL = try #require(URL(string: "https://synthetic.invalid/v1"))
        for invalid in [keyed, remote] {
            let transport = MockHTTPTransport()
            let probe = try await tester(for: invalid, key: nil, transport: transport)
            #expect((await probe.test(invalid)).failure == .invalidConfiguration)
            #expect(unavailable(await probe.catalog(for: invalid))?.failure == .invalidConfiguration)
            #expect(transport.recordedRequests().isEmpty)
        }
    }

    @Test func onlyGeminiResourceNamesDropTheModelsPrefix() {
        let bare = Data(#"{"models":["models/demo","demo"]}"#.utf8)
        let pair = Data(#"{"models":[{"name":"models/demo"},{"name":"demo"}]}"#.utf8)
        for body in [bare, pair] {
            #expect(ProviderConnectionTester.parseModelPage(from: body, type: .openAICompatible)?.models.map(\.id)
                == ["models/demo", "demo"])
            #expect(ProviderConnectionTester.parseModelPage(from: body, type: .gemini)?.models.map(\.id)
                == ["demo", "demo"])
            #expect(ProviderConnectionTester.parseModelPage(from: body, type: .geminiDecision)?.models.map(\.id)
                == ["demo", "demo"])
        }
    }

    @Test func localCatalogueDistinguishesEmptyMissingIneligibleAndUnverifiedGeneration() async throws {
        let endpoint = try #require(URL(string: "http://127.0.0.1:1234/v1/models"))
        let entry = ConfiguredProvider.lmStudio(model: "local-chat")
        let cases: [(String, ProviderConnectionFailure?, String)] = [
            (#"{"data":[]}"#, .invalidConfiguration, runtimeExpected(.localEmpty, legacy: appText("não anunciou nenhum modelo disponível", "advertised no available models"))),
            (#"{"data":[{"id":"other-local"}]}"#, .invalidConfiguration, runtimeExpected(.localMissing, legacy: appText("não anunciou o modelo escolhido", "did not advertise the selected model"))),
            (#"{"data":[{"id":"local-chat","remote_host":"https://synthetic.invalid"}]}"#, .invalidConfiguration,
             runtimeExpected(.localIneligible, legacy: appText("não o confirma como utilizável para conversa local", "does not establish that it is suitable for local chat"))),
            (#"{"data":[{"id":"local-chat"}]}"#, nil, runtimeExpected(.localSupported, legacy: appText("não confirma geração de texto, visão ou funcionamento offline", "does not verify text generation, vision or offline operation"))),
            ("<html>not an API</html>", .decoding, runtimeExpected(.localBadBody, legacy: appText("não devolveu uma lista de modelos reconhecível", "did not return a recognisable model list"))),
        ]
        for (body, failure, fragment) in cases {
            let transport = MockHTTPTransport()
            transport.addResponse(json(body), for: endpoint)
            let probe = try await tester(for: entry, key: nil, transport: transport)
            let report = await probe.test(entry)
            #expect(report.failure == failure)
            #expect(report.isSuccess == (failure == nil))
            #expect(report.messagePtBR.contains(fragment))
            #expect(report.httpStatus == 200)
            #expect(report.checkedEndpoint == "/v1/models")
            #expect(!report.messagePtBR.contains("synthetic.invalid"))
            #expect(transport.recordedRequests().count == 1)
            #expect(transport.recordedRequests().allSatisfy {
                $0.url == endpoint && $0.method == "GET" && $0.body == nil && $0.headers["Authorization"] == nil
            })
        }
        let emptyTransport = MockHTTPTransport()
        emptyTransport.addResponse(json(#"{"data":[]}"#), for: endpoint)
        let emptyProbe = try await tester(for: entry, key: nil, transport: emptyTransport)
        let missing = unavailable(await emptyProbe.listModels(for: entry))
        #expect(missing?.messagePtBR.contains(runtimeExpected(.localEmpty, legacy: appText("não anunciou nenhum modelo disponível", "advertised no available models"))) == true)
    }

    @Test func renamedLocalPresetKeepsLocalStatusMessagesWithoutExposingErrorBody() async throws {
        var entry = ConfiguredProvider.lmStudio(model: "local-chat")
        entry.id = ProviderID(rawValue: "local-studio-alias")
        let endpoint = try #require(URL(string: "http://127.0.0.1:1234/v1/models"))
        let cases: [(Int, ProviderConnectionFailure, String)] = [
            (401, .invalidConfiguration, runtimeExpected(.local401, legacy: appText("não envia chaves", "does not send keys"))),
            (402, .requestRejected, runtimeExpected(.local402, legacy: appText("servidor local recusou", "local server refused"))),
            (403, .invalidConfiguration, runtimeExpected(.local403, legacy: appText("não autorizou o pedido", "did not authorise the request"))),
            (404, .endpointNotFound, runtimeExpected(.local404, legacy: appText("não encontrou este endereço", "did not find this endpoint")).replacingOccurrences(of: #"\(status)"#, with: "404")),
            (408, .timeout, runtimeExpected(.local408, legacy: appText("erro de tempo limite", "request timeout"))),
            (422, .requestRejected, runtimeExpected(.local422, legacy: appText("servidor local recusou", "local server refused")).replacingOccurrences(of: #"\(status)"#, with: "422")),
            (503, .serverError, runtimeExpected(.local503, legacy: appText("temporariamente indisponível", "temporarily unavailable"))),
        ]
        for (status, failure, fragment) in cases {
            let transport = MockHTTPTransport()
            transport.addResponse(HTTPResponse(statusCode: status,
                body: Data(#"{"error":{"message":"synthetic private detail"}}"#.utf8)), for: endpoint)
            let probe = try await tester(for: entry, key: nil, transport: transport)
            let report = await probe.test(entry)
            #expect(report.failure == failure && !report.isSuccess)
            #expect(report.messagePtBR.contains(fragment))
            #expect(report.httpStatus == status && report.checkedEndpoint == "/v1/models")
            #expect(!report.messagePtBR.contains("synthetic private detail"))
            #expect(!report.messagePtBR.localizedCaseInsensitiveContains("credit"))
            #expect(!report.messagePtBR.localizedCaseInsensitiveContains("crédito"))
            #expect(transport.recordedRequests().count == 1)
        }
    }

    @Test func noCatalogueResponseNeverBecomesEvidenceOfModelAbsence() async throws {
        var entry = ConfiguredProvider.ollama(model: "local-chat")
        entry.id = ProviderID(rawValue: "local-ollama-alias")
        let endpoint = try #require(URL(string: "http://127.0.0.1:11434/v1/models"))
        let cases: [(LumiereError, ProviderConnectionFailure, String)] = [
            (.network("synthetic private URL"), .unreachable, runtimeExpected(.localNetwork, legacy: appText("contactar o servidor local", "reach the local server"))),
            (.timeout, .timeout, runtimeExpected(.localTimeout, legacy: appText("demorou demasiado a responder", "took too long to respond"))),
            (.decoding("synthetic private body"), .decoding, runtimeExpected(.localDecode, legacy: appText("lista de modelos reconhecível", "recognisable model list"))),
            (.http(status: 402, bodyPreview: "synthetic private body"), .requestRejected, runtimeExpected(.local402, legacy: appText("servidor local recusou", "local server refused"))),
        ]
        for (error, failure, fragment) in cases {
            let transport = MockHTTPTransport(routes: [MockHTTPRoute(url: endpoint, error: error)])
            let probe = try await tester(for: entry, key: nil, transport: transport)
            let report = await probe.test(entry)
            #expect(report.failure == failure && !report.isSuccess)
            #expect(report.messagePtBR.contains(fragment))
            #expect(!report.messagePtBR.contains("synthetic private"))
            #expect(!report.messagePtBR.contains(runtimeExpected(.absenceFragment, legacy: appText("não anunciou", "did not advertise"))))
            #expect(!report.messagePtBR.contains(runtimeExpected(.localEmpty, legacy: appText("não anunciou nenhum modelo disponível", "advertised no available models"))))
            #expect(!report.messagePtBR.contains(runtimeExpected(.localMissing, legacy: appText("não anunciou o modelo escolhido", "did not advertise the selected model"))))
            #expect(transport.recordedRequests().count == 1)
        }
    }

    @Test func localPaymentRefusalDoesNotSuggestAddingCredit() async throws {
        let endpoint = try #require(URL(string: "http://127.0.0.1:1234/v1/models"))
        let transport = MockHTTPTransport()
        transport.addResponse(HTTPResponse(statusCode: 402, body: Data("synthetic private detail".utf8)), for: endpoint)
        let entry = ConfiguredProvider.lmStudio(model: "local-chat")
        let probe = try await tester(for: entry, key: nil, transport: transport)
        let report = await probe.test(entry)
        #expect(report.failure == .requestRejected && !report.isSuccess)
        #expect(!report.messagePtBR.contains("synthetic private detail"))
        #expect(!report.messagePtBR.localizedCaseInsensitiveContains("credit"))
        #expect(!report.messagePtBR.localizedCaseInsensitiveContains("crédito"))
        #expect(transport.recordedRequests().count == 1)
    }

    // MARK: - QuebraGalho (OpenAI and Anthropic formats)

    @Test func quebraGalhoOpenAIFormatUsesBearerAndLeavesMediaKindsOut() async throws {
        let body = """
        {"object":"list","data":[
          {"id":"muse-ember-1.1","object":"model","owned_by":"muse","context_length":1048576,"vision":true,"tools":true,"type":"text"},
          {"id":"qg-image-1","object":"model","type":"image","supported_endpoints":["/v1/images/generations"]},
          {"id":"claude-opus-5.5","object":"model","context_length":null,"vision":null}
        ]}
        """
        let transport = StubTransport { [self] _ in json(body) }
        let entry = ConfiguredProvider.quebraGalho()
        let models = loaded(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(models.map(\.id) == ["claude-opus-5.5", "muse-ember-1.1"])
        #expect(models.last?.contextWindowTokens == 1_048_576)
        let request = try #require(transport.recordedRequests().first)
        #expect(request.url.absoluteString == "https://api.quebragalho.dev/v1/models")
        #expect(request.headers["Authorization"] == "Bearer test-key-1234567890")
    }

    @Test func quebraGalhoAnthropicFormatSendsXAPIKeyAndToleratesMissingPaginationFields() async throws {
        // The QuebraGalho catalog answers the same OpenAI-shaped body without has_more/last_id.
        let body = """
        {"object":"list","data":[{"id":"claude-sonnet-5.5","object":"model","context_length":1000000},{"id":"glm-5.4"}]}
        """
        let transport = StubTransport { [self] _ in json(body) }
        let entry = ConfiguredProvider.quebraGalhoAnthropic()
        let models = loaded(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(models.map(\.id) == ["claude-sonnet-5.5", "glm-5.4"])
        #expect(transport.recordedRequests().count == 1)
        let request = try #require(transport.recordedRequests().first)
        #expect(request.url.path == "/v1/models")
        #expect(request.headers["x-api-key"] == "test-key-1234567890")
        #expect(request.headers["anthropic-version"] != nil)
    }

    // MARK: - No silent results

    @Test func emptyListBecomesAnUnavailableMessage() async throws {
        for body in ["{\"data\":[]}", "{\"models\":[]}", "{\"data\":[{\"id\":\"  \"}]}"] {
            let transport = StubTransport { [self] _ in json(body) }
            let entry = ConfiguredProvider.quebraGalho()
            let report = unavailable(try await tester(for: entry, transport: transport).listModels(for: entry))
            #expect(report?.failure == .decoding, "body: \(body)")
            #expect(report?.messagePtBR.contains(runtimeExpected(.modelsEmpty, legacy: appText("nenhum modelo", "no models"))) == true, "body: \(body)")
        }
    }

    @Test func geminiListWithOnlyNonTextModelsIsReportedNotEmptyLoaded() async throws {
        let body = """
        {"models":[{"name":"models/text-embedding-5","supportedGenerationMethods":["embedContent"]}]}
        """
        let transport = StubTransport { [self] _ in json(body) }
        let entry = ConfiguredProvider.gemini()
        let report = unavailable(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(report?.messagePtBR.contains(runtimeExpected(.modelsIneligible, legacy: appText("nenhum modelo", "no models"))) == true)
    }

    @Test func htmlBodyAndErrorBodyGetDistinctMessages() async throws {
        let entry = ConfiguredProvider.quebraGalho()
        let html = StubTransport { _ in HTTPResponse(statusCode: 200, body: Data("<html><body>Welcome</body></html>".utf8)) }
        let htmlReport = unavailable(try await tester(for: entry, transport: html).listModels(for: entry))
        #expect(htmlReport?.failure == .decoding)
        #expect(htmlReport?.messagePtBR.contains(runtimeExpected(.modelsBadBody, legacy: appText("página ou texto", "page or text"))) == true)

        let errorBody = StubTransport { _ in HTTPResponse(statusCode: 200, body: Data("{\"error\":{\"message\":\"x\"}}".utf8)) }
        let errorReport = unavailable(try await tester(for: entry, transport: errorBody).listModels(for: entry))
        #expect(errorReport?.messagePtBR.contains(runtimeExpected(.modelsError, legacy: "erro")) == true)
    }

    @Test func httpFailuresAllBecomeUnavailableWithPortugueseMessages() async throws {
        let cases: [(Int, ProviderConnectionFailure)] = [
            (401, .rejectedKey), (403, .rejectedKey), (402, .insufficientBalance),
            (404, .endpointNotFound), (429, .rateLimited), (500, .serverError), (422, .requestRejected),
        ]
        for (status, failure) in cases {
            let transport = StubTransport { _ in
                HTTPResponse(statusCode: status, body: Data("{\"error\":{\"code\":\"invalid_api_key\"}}".utf8))
            }
            let entry = ConfiguredProvider.quebraGalho()
            let report = unavailable(try await tester(for: entry, transport: transport).listModels(for: entry))
            #expect(report?.failure == failure, "status \(status)")
            #expect(report?.messagePtBR.isEmpty == false, "status \(status)")
            #expect(report?.messagePtBR.contains("test-key") == false, "status \(status)")
        }
    }

    @Test func unreachableHostBecomesUnavailable() async throws {
        let transport = StubTransport { _ in throw URLError(.cannotConnectToHost) }
        let entry = ConfiguredProvider.quebraGalho()
        let report = unavailable(try await tester(for: entry, transport: transport).listModels(for: entry))
        #expect(report?.failure == .unreachable)
        #expect(report?.messagePtBR.isEmpty == false)
    }

    @Test func normalizedSortsCaseInsensitivelyAndKeepsFirstDuplicate() {
        let models = [
            ProviderModelInfo(id: "b-model", displayName: "first"),
            ProviderModelInfo(id: "A-model"),
            ProviderModelInfo(id: "b-model", displayName: "second"),
            ProviderModelInfo(id: "a-model"),
        ]
        let result = ProviderConnectionTester.normalized(models)
        #expect(result.map(\.id) == ["A-model", "a-model", "b-model"])
        #expect(result.last?.displayName == "first")
    }
}
