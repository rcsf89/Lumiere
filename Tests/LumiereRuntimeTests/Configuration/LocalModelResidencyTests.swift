import Foundation
import Testing
@testable import LumiereRuntime
import LumiereCore
import LumierePlatform
import LumiereProviders

/// Every request is intercepted by StubTransport; no server, microphone,
/// credential or model is actually opened.
@Suite struct LocalModelResidencyTests {
    private actor ForbiddenSecrets: SecretStore {
        var accesses = 0
        func secret(for ref: SecretRef) async throws -> Secret? { accesses += 1; return nil }
        func setSecret(_ secret: Secret, for ref: SecretRef) async throws { accesses += 1 }
        func removeSecret(for ref: SecretRef) async throws { accesses += 1 }
    }

    private static func json(_ text: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse(statusCode: status, body: Data(text.utf8))
    }

    @Test func explicitOllamaTestReadsResidencyOnSameOriginWithoutInferenceOrKeys() async throws {
        let entry = ConfiguredProvider.ollama(model: "models/demo")
        let secrets = ForbiddenSecrets()
        let transport = StubTransport { request in
            switch request.url.path {
            case "/v1/models": Self.json(#"{"data":[{"id":"models/demo:latest"}]}"#)
            case "/api/ps": Self.json(#"{"models":[{"name":"models/demo","model":"models/demo:latest"}]}"#)
            default: Self.json("unexpected", status: 500)
            }
        }
        let tester = ProviderConnectionTester(secretStore: secrets, transport: transport)
        let report = await tester.test(entry, includeLocalResidency: true)
        #expect(report.isSuccess)
        #expect(report.localModelResidency == .advertisedLoaded)
        #expect(report.checkedEndpoint == "/v1/models")
        #expect(!report.performedPaidCall)
        let requests = transport.recordedRequests()
        #expect(requests.map { $0.url.path } == ["/v1/models", "/api/ps"])
        #expect(requests.allSatisfy { $0.url.host == "127.0.0.1" && $0.url.port == 11434 &&
            $0.method == "GET" && $0.headers == ["Accept": "application/json"] && $0.body == nil &&
            $0.url.query == nil && $0.url.fragment == nil })
        #expect(requests.last?.timeout == .seconds(2))
        #expect(requests.allSatisfy { $0.maximumResponseBytes == LocalModelResidency.maximumResponseBytes })
        #expect(await secrets.accesses == 0)
    }

    @Test func standardTestsAndCatalogListingDoNotProbeResidency() async throws {
        let entry = ConfiguredProvider.lmStudio(model: "local-chat")
        let secrets = ForbiddenSecrets()
        let transport = StubTransport { _ in Self.json(#"{"data":[{"id":"local-chat"}]}"#) }
        let tester = ProviderConnectionTester(secretStore: secrets, transport: transport)
        let report = await tester.test(entry)
        #expect(report.isSuccess)
        #expect(report.localModelResidency == nil)
        let listing = await tester.listModels(for: entry)
        guard case let .loaded(models) = listing else { Issue.record("Expected catalog"); return }
        #expect(models.map(\.id) == ["local-chat"])
        #expect(transport.recordedRequests().map { $0.url.path } == ["/v1/models", "/v1/models"])
        #expect(transport.recordedRequests().allSatisfy { $0.maximumResponseBytes == nil })
        #expect(await secrets.accesses == 0)
    }

    @Test func failedCatalogOrInvalidConfigurationNeverProbesNativeEndpoint() async throws {
        let entry = ConfiguredProvider.ollama(model: "local-chat")
        let secrets = ForbiddenSecrets()
        let cases: [String] = [#"{"data":[]}"#, #"{"data":[{"id":"another"}]}"#,
                               #"{"data":[{"id":"local-chat","remote_host":"https://synthetic.invalid"}]}"#,
                               "not JSON"]
        for body in cases {
            let transport = StubTransport { _ in Self.json(body) }
            let tester = ProviderConnectionTester(secretStore: secrets, transport: transport)
            let report = await tester.test(entry, includeLocalResidency: true)
            #expect(!report.isSuccess)
            #expect(report.localModelResidency == nil)
            #expect(transport.recordedRequests().map { $0.url.path } == ["/v1/models"])
        }
        var keyed = entry
        keyed.secretRef = SecretRef(name: "fixture.local.key")
        var hosted = entry
        hosted.baseURL = try #require(URL(string: "https://synthetic.invalid/v1"))
        let cloud = ConfiguredProvider.ollama(model: "local-chat:cloud")
        let transport = StubTransport { _ in Self.json("unexpected") }
        let tester = ProviderConnectionTester(secretStore: secrets, transport: transport)
        for invalid in [keyed, hosted, cloud] {
            let report = await tester.test(invalid, includeLocalResidency: true)
            #expect(!report.isSuccess)
            #expect(report.localModelResidency == nil)
        }
        #expect(transport.recordedRequests().isEmpty)
        #expect(await secrets.accesses == 0)
    }

    @Test(arguments: [false, true])
    func contradictoryDuplicateLocalRowsCannotConfirmTheSelectedModel(_ negativeFirst: Bool) async throws {
        let entry = ConfiguredProvider.ollama(model: "local-chat:latest")
        let good = #"{"id":"local-chat:latest"}"#
        let negatives = [
            #"{"id":"local-chat:latest","remote_host":"https://synthetic.invalid","vision":true,"tools":true}"#,
            #"{"id":"local-chat:latest","type":"embedding","vision":true,"tools":true}"#,
        ]
        for negative in negatives {
            let rows = negativeFirst ? [negative, good] : [good, negative]
            let body = "{\"data\":[" + (rows + [#"{"id":"another-local"}"#]).joined(separator: ",") + "]}"
            let secrets = ForbiddenSecrets()
            let transport = StubTransport { request in
                request.url.path == "/v1/models" ? Self.json(body)
                    : Self.json(#"{"models":[{"name":"local-chat:latest"}]}"#)
            }
            let tester = ProviderConnectionTester(secretStore: secrets, transport: transport)
            let report = await tester.test(entry, includeLocalResidency: true)
            #expect(!report.isSuccess)
            #expect(report.failure == .invalidConfiguration)
            #expect(report.localModelResidency == nil)
            let listing = await tester.listModels(for: entry)
            guard case let .loaded(useful) = listing else { Issue.record("Expected the other local model"); continue }
            #expect(useful.map(\.id) == ["another-local"])
            let catalog = await tester.catalog(for: entry)
            guard case let .loaded(all) = catalog else { Issue.record("Expected catalogue records"); continue }
            let selected = try #require(all.first(where: { $0.id == entry.model }))
            #expect(all.count == 2)
            #expect(!selected.serves(entry))
            #expect(!selected.supportsImageInput)
            #expect(!selected.supportsTools)
            #expect(!report.messagePtBR.contains("synthetic.invalid"))
            #expect(transport.recordedRequests().map { $0.url.path } == ["/v1/models", "/v1/models", "/v1/models"])
            #expect(transport.recordedRequests().allSatisfy { $0.method == "GET" && $0.body == nil && $0.url.host == "127.0.0.1" && $0.headers == ["Accept": "application/json"] })
            #expect(await secrets.accesses == 0)
        }
    }

    @Test(arguments: [false, true])
    func benignDuplicateLocalRowsDoNotPromoteCapabilities(_ richerFirst: Bool) async throws {
        let entry = ConfiguredProvider.ollama(model: "local-chat:latest")
        let plain = #"{"id":"local-chat:latest"}"#
        let richer = #"{"id":"local-chat:latest","vision":true,"tools":true}"#
        let rows = richerFirst ? [richer, plain] : [plain, richer]
        let body = "{\"data\":[" + rows.joined(separator: ",") + "]}"
        let secrets = ForbiddenSecrets()
        let transport = StubTransport { request in
            request.url.path == "/v1/models" ? Self.json(body)
                : Self.json(#"{"models":[{"name":"local-chat:latest"}]}"#)
        }
        let tester = ProviderConnectionTester(secretStore: secrets, transport: transport)
        let report = await tester.test(entry, includeLocalResidency: true)
        #expect(report.isSuccess)
        #expect(report.localModelResidency == .advertisedLoaded)
        guard case let .loaded(models) = await tester.listModels(for: entry) else {
            Issue.record("Expected one useful local model"); return
        }
        #expect(models.map(\.id) == [entry.model])
        #expect(models.first?.supportsImageInput == false)
        #expect(models.first?.supportsTools == false)
        #expect(transport.recordedRequests().map { $0.url.path } == ["/v1/models", "/api/ps", "/v1/models"])
        #expect(await secrets.accesses == 0)
    }

    @Test func ordinaryHostedDedupStillKeepsTheOriginalFirstRecord() {
        let first = ProviderModelInfo(id: "fixture", displayName: "first", supportsImageInput: true)
        let second = ProviderModelInfo(id: "fixture", kind: "embedding", capabilityHints: [SessionProviderPolicy.remoteCatalogHint])
        #expect(ProviderConnectionTester.normalized([first, second]) == [first])
        #expect(ProviderConnectionTester.normalized([second, first]) == [second])
    }

    @Test func explicitTestRespectsCustomPathAndDoesNotGuessANativeEndpoint() async throws {
        let entry = ConfiguredProvider.lmStudio(model: "local-chat", baseURL: try #require(URL(string: "http://localhost:9000/proxy/v1")))
        let transport = StubTransport { _ in Self.json(#"{"data":[{"id":"local-chat"}]}"#) }
        let tester = ProviderConnectionTester(secretStore: ForbiddenSecrets(), transport: transport)
        let report = await tester.test(entry, includeLocalResidency: true)
        #expect(report.isSuccess)
        #expect(report.localModelResidency == .unknown)
        #expect(transport.recordedRequests().map { $0.url.path } == ["/proxy/v1/models"])
    }

    @Test func oldOllamaFallbackStillRunsAReadOnlyResidencyCheck() async throws {
        let entry = ConfiguredProvider.ollama(model: "local-chat")
        let transport = StubTransport { request in
            switch request.url.path {
            case "/v1/models": Self.json("not found", status: 404)
            case "/api/tags": Self.json(#"{"models":[{"name":"local-chat:latest"}]}"#)
            case "/api/ps": Self.json(#"{"models":[]}"#)
            default: Self.json("unexpected", status: 500)
            }
        }
        let report = await ProviderConnectionTester(secretStore: ForbiddenSecrets(), transport: transport)
            .test(entry, includeLocalResidency: true)
        #expect(report.isSuccess)
        #expect(report.checkedEndpoint == "/api/tags")
        #expect(report.localModelResidency == .advertisedNotLoaded)
        #expect(transport.recordedRequests().map { $0.url.path } == ["/v1/models", "/api/tags", "/api/ps"])
    }

    @Test func missingOrRejectedNativeMetadataDoesNotInvalidateCatalogOrClaimNotLoaded() async throws {
        let entry = ConfiguredProvider.lmStudio(model: "local-chat")
        for status in [200, 302, 401, 403, 404, 500] {
            let transport = StubTransport { request in
                request.url.path == "/v1/models" ? Self.json(#"{"data":[{"id":"local-chat"}]}"#)
                    : Self.json("private synthetic metadata", status: status)
            }
            let report = await ProviderConnectionTester(secretStore: ForbiddenSecrets(), transport: transport)
                .test(entry, includeLocalResidency: true)
            #expect(report.isSuccess)
            #expect(report.localModelResidency == .unknown)
            #expect(report.httpStatus == 200)
            #expect(!report.messagePtBR.contains("private synthetic metadata"))
            #expect(transport.recordedRequests().map { $0.url.path } == ["/v1/models", "/api/v1/models"])
        }
    }

    @Test func oversizedInjectedCatalogOrMetadataFailsBeforeParsingAndDoesNotMakeExtraRequests() async {
        let entry = ConfiguredProvider.ollama(model: "local-chat")
        let oversized = HTTPResponse(statusCode: 200, body: Data(repeating: 0x20, count: LocalModelResidency.maximumResponseBytes + 1))
        let secrets = ForbiddenSecrets()
        let first = StubTransport { _ in oversized }
        let failed = await ProviderConnectionTester(secretStore: secrets, transport: first).test(entry, includeLocalResidency: true)
        #expect(!failed.isSuccess)
        #expect(failed.failure == .decoding)
        #expect(failed.localModelResidency == nil)
        #expect(first.recordedRequests().map { $0.url.path } == ["/v1/models"])
        let second = StubTransport { request in
            request.url.path == "/v1/models" ? Self.json(#"{"data":[{"id":"local-chat"}]}"#) : oversized
        }
        let unknown = await ProviderConnectionTester(secretStore: secrets, transport: second).test(entry, includeLocalResidency: true)
        #expect(unknown.isSuccess)
        #expect(unknown.localModelResidency == .unknown)
        #expect(second.recordedRequests().map { $0.url.path } == ["/v1/models", "/api/ps"])
        #expect(second.recordedRequests().allSatisfy { $0.maximumResponseBytes == LocalModelResidency.maximumResponseBytes })
        #expect(await secrets.accesses == 0)
    }

    @Test func nativeModelMatchingNeverGuessesNamespaceTagOrMalformedList() {
        let cases: [(String, LocalModelResidency)] = [
            (#"{"models":[{"name":"scope/demo:latest"}]}"#, .advertisedLoaded),
            (#"{"models":[{"model":"scope/demo"}]}"#, .advertisedLoaded),
            (#"{"models":[{"name":"other/demo:latest"}]}"#, .advertisedNotLoaded),
            (#"{"models":[{"name":"scope/demo:other"}]}"#, .advertisedNotLoaded),
            (#"{"models":[]}"#, .advertisedNotLoaded),
            (#"{"models":[{}]}"#, .unknown),
            (#"{"models":[{"name":"scope/demo","model":"scope/other"}]}"#, .unknown),
            (#"{"models":[{"name":"scope/demo"},{"name":123}]}"#, .unknown),
            (#"{"not_models":[]}"#, .unknown),
        ]
        for (body, expected) in cases {
            #expect(LocalModelResidency.fromNativeResponse(Data(body.utf8), server: "ollama", selectedID: "scope/demo:latest") == expected)
        }
        #expect(LocalModelResidency.fromNativeResponse(Data(repeating: 32, count: 1_048_577), server: "ollama", selectedID: "scope/demo") == .unknown)
    }

    @Test func lmStudioMatchesRealInstanceIdentityNotDownloadedCatalogOrAnotherAlias() async throws {
        let cases: [(String, LocalModelResidency)] = [
            (#"{"models":[{"key":"model-A","type":"llm","loaded_instances":[{"id":"local-chat"}]}]}"#, .advertisedLoaded),
            (#"{"models":[{"key":"local-chat","type":"llm","loaded_instances":[{"id":"local-chat"}]}]}"#, .advertisedLoaded),
            (#"{"models":[{"key":"local-chat","type":"llm","loaded_instances":[]}]}"#, .advertisedNotLoaded),
            (#"{"models":[{"key":"local-chat","type":"llm","loaded_instances":[{"id":"another-alias"}]}]}"#, .unknown),
            (#"{"models":[{"key":"local-chat","type":"embedding","loaded_instances":[{"id":"local-chat"}]}]}"#, .unknown),
            (#"{"models":[{"key":"model-A","type":"llm","loaded_instances":[]}]}"#, .unknown),
            (#"{"models":[{"key":"local-chat","type":"llm"}]}"#, .unknown),
            (#"{"models":[{"key":"local-chat","type":"llm","loaded_instances":[]},{"key":"other","type":"llm","loaded_instances":[{"id":"local-chat"}]}]}"#, .unknown),
            (#"{"models":[{"key":"model-A","type":"llm","loaded_instances":[{"id":"local-chat"}]},{"key":"model-B","type":"llm","loaded_instances":[{"id":"local-chat"}]}]}"#, .unknown),
        ]
        for (body, expected) in cases {
            let transport = StubTransport { request in
                request.url.path == "/v1/models" ? Self.json(#"{"data":[{"id":"local-chat"}]}"#) : Self.json(body)
            }
            let report = await ProviderConnectionTester(secretStore: ForbiddenSecrets(), transport: transport)
                .test(.lmStudio(model: "local-chat"), includeLocalResidency: true)
            #expect(report.isSuccess)
            #expect(report.localModelResidency == expected)
            #expect(transport.recordedRequests().last?.url.path == "/api/v1/models")
        }
    }

    @Test func cancelledCallerDoesNotOpenAnyLocalConnection() async throws {
        let transport = StubTransport { _ in Self.json(#"{"data":[{"id":"local-chat"}]}"#) }
        let tester = ProviderConnectionTester(secretStore: ForbiddenSecrets(), transport: transport)
        let report = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await tester.test(.ollama(model: "local-chat"), includeLocalResidency: true)
        }.value
        #expect(report.failure == .cancelled)
        #expect(!report.isSuccess)
        #expect(report.localModelResidency == nil)
        #expect(transport.recordedRequests().isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func cancellationDuringNativeProbeDoesNotPublishAStaleSuccess() async throws {
        let latch = LoopLatch()
        let transport = StubTransport { request in
            if request.url.path == "/v1/models" { return Self.json(#"{"data":[{"id":"local-chat"}]}"#) }
            // Return a late success even on cancellation (an uncooperative result).
            await latch.enterAndWait()
            return Self.json(#"{"models":[{"name":"local-chat"}]}"#)
        }
        let tester = ProviderConnectionTester(secretStore: ForbiddenSecrets(), transport: transport)
        let task = Task { await tester.test(.ollama(model: "local-chat"), includeLocalResidency: true) }
        let didStart = await latch.waitUntilEntered()
        task.cancel()
        await latch.open()
        let report = await task.value
        #expect(didStart)
        #expect(report.failure == .cancelled)
        #expect(!report.isSuccess)
        #expect(report.localModelResidency == nil)
        #expect(transport.recordedRequests().map { $0.url.path } == ["/v1/models", "/api/ps"])
    }

    @Test func allSevenInterfaceLanguagesProvideDistinctClosedDiagnosticStates() {
        for language in InterfaceLanguage.allCases {
            let messages = [LocalModelResidency.advertisedLoaded, .advertisedNotLoaded, .unknown].map {
                $0.interfaceMessage(language: language)
            }
            #expect(messages.allSatisfy { !$0.isEmpty && !$0.contains(#"\("#) })
            #expect(Set(messages).count == 3)
        }
    }
}
