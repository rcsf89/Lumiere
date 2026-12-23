import Foundation
import Testing
import VersaillesCore
@testable import VersaillesProviders

private final class RecordingStreamTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [HTTPRequest] = []
    private let chunks: [Data]
    private let errorToThrow: Error?

    init(chunks: [Data] = [], error: Error? = nil) {
        self.chunks = chunks
        self.errorToThrow = error
    }

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    private func record(_ request: HTTPRequest) {
        lock.lock()
        _requests.append(request)
        lock.unlock()
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        record(request)
        if let errorToThrow { throw errorToThrow }
        return HTTPResponse(statusCode: 200, headers: [:], body: Data())
    }

    func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        record(request)
        let chunks = self.chunks
        let errorToThrow = self.errorToThrow
        return AsyncThrowingStream { continuation in
            if let errorToThrow {
                continuation.finish(throwing: errorToThrow)
                return
            }
            for chunk in chunks {
                continuation.yield(chunk)
            }
            continuation.finish()
        }
    }
}

@Suite("Azure AI Speech Neural PT-PT TTS")
struct AzureSpeechPortugalTTSProviderTests {
    @Test("region validation prevents SSRF and builds official HTTPS Microsoft endpoint")
    func regionValidationAndEndpoint() {
        let valid = AzureSpeechPortugalConfiguration(region: "WestEurope", apiKey: Secret("k"))
        #expect(valid.endpointURL?.absoluteString == "https://westeurope.tts.speech.microsoft.com/cognitiveservices/v1")

        for bad in ["", "a", "west.europe", "westeurope/evil", "westeurope@attacker.invalid", "-westeurope", "westeurope-", "west europe"] {
            let cfg = AzureSpeechPortugalConfiguration(region: bad, apiKey: Secret("k"))
            #expect(cfg.endpointURL == nil)
        }
    }

    @Test("SSML escapes XML metacharacters and strips control chars to prevent tag injection")
    func ssmlEscapingPreventsInjection() {
        let ssml = AzureSpeechPortugalSSML.build(
            text: "Olá <break time=\"5s\"/> & 'Lumière'\u{0007}!",
            voice: .raquel,
            speakingRate: 1.1,
            pitchPercent: -5
        )
        #expect(ssml.contains("xml:lang=\"pt-PT\""))
        #expect(ssml.contains("name=\"pt-PT-RaquelNeural\""))
        #expect(ssml.contains("rate=\"+10%\" pitch=\"-5%\""))
        #expect(ssml.contains("Olá &lt;break time=&quot;5s&quot;/&gt; &amp; &apos;Lumière&apos;!"))
        #expect(!ssml.contains("<break"))
        #expect(!ssml.contains("\u{0007}"))
    }

    @Test("voice resolution accepts only European Portuguese neural voices and rejects PT-BR/EN")
    func strictPortugalVoiceResolution() {
        #expect(AzurePortugalVoice.resolve("pt-PT-RaquelNeural") == .raquel)
        #expect(AzurePortugalVoice.resolve("duarte") == .duarte)
        #expect(AzurePortugalVoice.resolve("Fernanda") == .fernanda)
        #expect(AzurePortugalVoice.resolve("pt-BR-FranciscaNeural") == nil)
        #expect(AzurePortugalVoice.resolve("en-US-JennyNeural") == nil)
        #expect(AzurePortugalVoice.resolve("alloy") == nil)
    }

    @Test("synthesize streams 24kHz mono PCM16 chunks with odd-byte alignment and exact headers")
    func synthesizeStreamsAlignedPCM16() async throws {
        // 3 bytes + 5 bytes = 8 bytes total (4 PCM16 samples): must emit 2 bytes then 6 bytes.
        let transport = RecordingStreamTransport(chunks: [
            Data([0x01, 0x02, 0x03]),
            Data([0x04, 0x05, 0x06, 0x07, 0x08]),
        ])
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("azure-secret-test")),
            transport: transport
        )

        var received: [AudioChunk] = []
        for try await chunk in provider.synthesize("Olá, bom dia!", voice: "duarte", locale: "pt-PT") {
            received.append(chunk)
        }

        #expect(received.count == 2)
        #expect(received[0].data == Data([0x01, 0x02]))
        #expect(received[1].data == Data([0x03, 0x04, 0x05, 0x06, 0x07, 0x08]))
        #expect(received[0].format == AudioFormat(sampleRate: 24_000, channelCount: 1, encoding: .pcmInt16))
        #expect(received[0].hostTimeNanos == 0)
        #expect(received[1].hostTimeNanos > 0)

        let req = try #require(transport.requests.first)
        #expect(req.url.absoluteString == "https://westeurope.tts.speech.microsoft.com/cognitiveservices/v1")
        #expect(req.headers["Ocp-Apim-Subscription-Key"] == "azure-secret-test")
        #expect(req.headers["Content-Type"] == "application/ssml+xml")
        #expect(req.headers["X-Microsoft-OutputFormat"] == "raw-24khz-16bit-mono-pcm")
        let bodyText = String(decoding: req.body ?? Data(), as: UTF8.self)
        #expect(bodyText.contains("pt-PT-DuarteNeural"))
    }

    @Test("rejects pt-BR locale, non-PT-PT voice, and missing key before any HTTP call")
    func rejectsInvalidLocaleVoiceAndMissingKeyWithoutNetwork() async {
        let transport = RecordingStreamTransport()
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("azure-secret-test")),
            transport: transport
        )

        await #expect(throws: VersaillesError.self) {
            for try await _ in provider.synthesize("Olá", voice: nil, locale: "pt-BR") {}
        }
        await #expect(throws: VersaillesError.self) {
            for try await _ in provider.synthesize("Olá", voice: "pt-BR-FranciscaNeural", locale: "pt-PT") {}
        }

        let noKeyProvider = AzureSpeechPortugalTTSProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: nil),
            transport: transport
        )
        await #expect(throws: VersaillesError.self) {
            for try await _ in noKeyProvider.synthesize("Olá", voice: nil, locale: "pt-PT") {}
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("maps HTTP 401 and 429 F0 quota errors safely without leaking subscription key")
    func mapsHTTPErrorsSafely() async {
        let secret = "super-secret-azure-key-999"
        for status in [401, 429, 503] {
            let transport = RecordingStreamTransport(error: VersaillesError.http(status: status, bodyPreview: "raw"))
            let provider = AzureSpeechPortugalTTSProvider(
                configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret(secret)),
                transport: transport
            )
            do {
                for try await _ in provider.synthesize("Teste", voice: nil, locale: "pt-PT") {}
                Issue.record("Expected HTTP \(status) error")
            } catch let error as VersaillesError {
                let text = String(describing: error)
                #expect(!text.contains(secret))
                #expect(text.contains("\(status)"))
            } catch {
                Issue.record("Unexpected error type: \(error)")
            }
        }
    }

    @Test("capability policy enforces opt-in, validated endpoint/voice, and strict pt-PT for Azure Speech")
    func capabilityPolicyEnforcesAzureSpeechRules() {
        let withoutOptIn = VoiceAndVisionCapabilityPolicy.evaluate(
            .textToSpeech,
            context: ModalityEvaluationContext(
                provider: .azureSpeechPortugalTTS,
                userOptedIn: false,
                endpointValidated: true,
                modelValidated: true,
                locale: "pt-PT"
            )
        )
        #expect(!withoutOptIn.isAllowed)

        let ptBRDenied = VoiceAndVisionCapabilityPolicy.evaluate(
            .textToSpeech,
            context: ModalityEvaluationContext(
                provider: .azureSpeechPortugalTTS,
                userOptedIn: true,
                endpointValidated: true,
                modelValidated: true,
                locale: "pt-BR"
            )
        )
        #expect(!ptBRDenied.isAllowed)

        let allowed = VoiceAndVisionCapabilityPolicy.evaluate(
            .textToSpeech,
            context: ModalityEvaluationContext(
                provider: .azureSpeechPortugalTTS,
                userOptedIn: true,
                endpointValidated: true,
                modelValidated: true,
                locale: "pt-PT"
            )
        )
        #expect(allowed.isAllowed)
    }
}
