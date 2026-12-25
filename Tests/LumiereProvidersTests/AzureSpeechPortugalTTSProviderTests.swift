import Foundation
import Testing
import LumiereCore
@testable import LumiereProviders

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

private final class SequencedStreamTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [HTTPRequest] = []
    private let errorOnRequest: Int?
    private let hangFirstRequest: Bool

    init(errorOnRequest: Int? = nil, hangFirstRequest: Bool = false) {
        self.errorOnRequest = errorOnRequest
        self.hangFirstRequest = hangFirstRequest
    }

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    private func record(_ request: HTTPRequest) -> Int {
        lock.lock()
        defer { lock.unlock() }
        _requests.append(request)
        return _requests.count
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        _ = record(request)
        return HTTPResponse(statusCode: 200, headers: [:], body: Data())
    }

    func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        let number = record(request)
        let errorOnRequest = self.errorOnRequest
        let hangFirstRequest = self.hangFirstRequest
        return AsyncThrowingStream { continuation in
            if number == errorOnRequest {
                continuation.finish(
                    throwing: LumiereError.http(status: 503, bodyPreview: "fake")
                )
                return
            }
            continuation.yield(Data([UInt8(number), 0x00]))
            if hangFirstRequest && number == 1 {
                let task = Task {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            } else {
                continuation.finish()
            }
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

    @Test("empty or incomplete PCM cannot report successful speech")
    func incompletePCMDoesNotSucceed() async {
        let cases: [[UInt8]] = [[], [0x01], [0x01, 0x02, 0x03]]
        for bytes in cases {
            let provider = AzureSpeechPortugalTTSProvider(
                configuration: .init(region: "westeurope", apiKey: Secret("test-only")),
                transport: RecordingStreamTransport(chunks: [Data(bytes)])
            )
            await #expect(throws: LumiereError.self) {
                for try await _ in provider.synthesize("Bom dia", voice: nil, locale: "pt-PT") {}
            }
        }
    }

    @Test("rejects pt-BR locale, non-PT-PT voice, and missing key before any HTTP call")
    func rejectsInvalidLocaleVoiceAndMissingKeyWithoutNetwork() async {
        let transport = RecordingStreamTransport()
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("azure-secret-test")),
            transport: transport
        )

        await #expect(throws: LumiereError.self) {
            for try await _ in provider.synthesize("Olá", voice: nil, locale: "pt-BR") {}
        }
        await #expect(throws: LumiereError.self) {
            for try await _ in provider.synthesize("Olá", voice: "pt-BR-FranciscaNeural", locale: "pt-PT") {}
        }

        let noKeyProvider = AzureSpeechPortugalTTSProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: nil),
            transport: transport
        )
        await #expect(throws: LumiereError.self) {
            for try await _ in noKeyProvider.synthesize("Olá", voice: nil, locale: "pt-PT") {}
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("maps HTTP 401 and 429 F0 quota errors safely without leaking subscription key")
    func mapsHTTPErrorsSafely() async {
        let secret = "super-secret-azure-key-999"
        for status in [401, 429, 503] {
            let transport = RecordingStreamTransport(error: LumiereError.http(status: status, bodyPreview: "raw"))
            let provider = AzureSpeechPortugalTTSProvider(
                configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret(secret)),
                transport: transport
            )
            do {
                for try await _ in provider.synthesize("Teste", voice: nil, locale: "pt-PT") {}
                Issue.record("Expected HTTP \(status) error")
            } catch let error as LumiereError {
                let text = String(describing: error)
                #expect(!text.contains(secret))
                #expect(text.contains("\(status)"))
            } catch {
                Issue.record("Unexpected error type: \(error)")
            }
        }
    }

    @Test("multilingual catalog supports PT-PT, EN-GB, EN-US, ES-ES, and FR-FR while rejecting PT-BR")
    func multilingualCatalogResolution() {
        #expect(AzureNeuralVoice.resolve("pt-PT-RaquelNeural") == .ptPTRaquel)
        #expect(AzureNeuralVoice.resolve("sonia") == .enGBSonia)
        #expect(AzureNeuralVoice.resolve("ava") == .enUSAvaMultilingual)
        #expect(AzureNeuralVoice.resolve("en-US-AriaNeural") == .enUSAria)
        #expect(AzureNeuralVoice.resolve("elvira") == .esESElvira)
        #expect(AzureNeuralVoice.resolve("álvaro") == .esESAlvaro)
        #expect(AzureNeuralVoice.resolve("denise") == .frFRDenise)
        #expect(AzureNeuralVoice.resolve("vivienne") == .frFRVivienneMultilingual)
        #expect(AzureNeuralVoice.resolve("rémy") == .frFRRemyMultilingual)
        #expect(AzureNeuralVoice.resolve("pt-BR-FranciscaNeural") == nil)
        #expect(AzureNeuralVoice.resolve("alloy") == nil)

        #expect(AzureNeuralVoice.voices(for: .portuguesePortugal).count == 3)
        #expect(AzureNeuralVoice.voices(for: .englishUK).count == 2)
        #expect(AzureNeuralVoice.voices(for: .englishUS).count == 4)
        #expect(AzureNeuralVoice.voices(for: .spanishSpain).count == 3)
        #expect(AzureNeuralVoice.voices(for: .frenchFrance).count == 4)
    }

    @Test("synthesize selects language-matched voices for EN, ES, FR and rejects voice/locale mismatch")
    func synthesizeSupportsEnglishSpanishFrenchAndRejectsMismatch() async throws {
        let transport = RecordingStreamTransport(chunks: [Data([0x10, 0x20])])
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("azure-secret-test")),
            transport: transport
        )

        // English (UK) explicit voice
        for try await _ in provider.synthesize("Good evening!", voice: "sonia", locale: "en-GB") {}
        // Spanish (Spain) default voice for es-ES
        for try await _ in provider.synthesize("¡Hola!", voice: nil, locale: "es-ES") {}
        // French (France) explicit multilingual voice
        for try await _ in provider.synthesize("Bonjour!", voice: "vivienne", locale: "fr-FR") {}

        #expect(transport.requests.count == 3)
        let bodies = transport.requests.map { String(decoding: $0.body ?? Data(), as: UTF8.self) }
        #expect(bodies[0].contains("xml:lang=\"en-GB\"") && bodies[0].contains("en-GB-SoniaNeural"))
        #expect(bodies[1].contains("xml:lang=\"es-ES\"") && bodies[1].contains("es-ES-ElviraNeural"))
        #expect(bodies[2].contains("xml:lang=\"fr-FR\"") && bodies[2].contains("fr-FR-VivienneMultilingualNeural"))

        // Mismatched voice and locale must fail closed without sending HTTP
        await #expect(throws: LumiereError.self) {
            for try await _ in provider.synthesize("Bonjour!", voice: "raquel", locale: "fr-FR") {}
        }
        #expect(transport.requests.count == 3)
    }

    @Test("long Azure TTS text is segmented within scalar budget without breaking PT-PT tokens")
    func longTextSegmentation() {
        #expect(AzureSpeechPortugalTextSegmenter.segments(
            for: String(repeating: "a", count: 4_000)
        ).count == 1)

        let sentence = "Acentuação PT-PT, valor 3,14 e https://exemplo.pt/a.b 😀. "
        let text = "INÍCIO. " + String(repeating: sentence, count: 90) + "FIM."
        let segments = AzureSpeechPortugalTextSegmenter.segments(for: text)
        #expect(segments.count >= 3)
        #expect(segments.allSatisfy {
            $0.unicodeScalars.count
                <= AzureSpeechPortugalTextSegmenter.longTextChunkScalarLimit
        })
        #expect(segments.first?.hasPrefix("INÍCIO.") == true)
        #expect(segments.last?.hasSuffix("FIM.") == true)
        let joined = segments.joined(separator: " ")
        #expect(joined.contains("3,14"))
        #expect(joined.contains("https://exemplo.pt/a.b"))
        #expect(joined.filter { $0 == "😀" }.count == 90)
    }

    @Test("synthesize sends long text sequentially in ordered escaped requests")
    func synthesizeLongTextSequentially() async throws {
        let transport = SequencedStreamTransport()
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: .init(region: "westeurope", apiKey: Secret("test-only")),
            transport: transport
        )
        let text = "INÍCIO & <teste>. "
            + String(repeating: "Frase PT-PT com acentuação. ", count: 160)
            + "FIM."
        for try await _ in provider.synthesize(text, voice: nil, locale: "pt-PT") {}

        #expect(transport.requests.count >= 3)
        let bodies = transport.requests.map {
            String(decoding: $0.body ?? Data(), as: UTF8.self)
        }
        #expect(bodies.first?.contains("INÍCIO &amp; &lt;teste&gt;.") == true)
        #expect(bodies.last?.contains("FIM.") == true)
        #expect(bodies.allSatisfy { $0.contains("pt-PT-RaquelNeural") })
    }

    @Test("cancelling long Azure TTS does not send the next segment")
    func cancellingLongTextStopsBeforeNextRequest() async throws {
        let transport = SequencedStreamTransport(hangFirstRequest: true)
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: .init(region: "westeurope", apiKey: Secret("test-only")),
            transport: transport
        )
        let text = String(repeating: "Frase longa PT-PT. ", count: 260)
        let consumer = Task {
            for try await _ in provider.synthesize(text, voice: nil, locale: "pt-PT") {}
        }
        // Wait until the first fake request is in flight, then cancel while
        // its audio stream is still open.
        for _ in 0..<100 where transport.requests.isEmpty {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        #expect(transport.requests.count == 1)
        consumer.cancel()
        _ = await consumer.result
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(transport.requests.count == 1)
    }

    @Test("error in a later Azure TTS segment stops without retry or fallback")
    func laterSegmentErrorStopsWithoutRetry() async {
        let transport = SequencedStreamTransport(errorOnRequest: 2)
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: .init(region: "westeurope", apiKey: Secret("test-only")),
            transport: transport
        )
        let text = String(repeating: "Frase longa PT-PT. ", count: 260)
        await #expect(throws: LumiereError.self) {
            for try await _ in provider.synthesize(text, voice: nil, locale: "pt-PT") {}
        }
        #expect(transport.requests.count == 2)
    }

    @Test("an incomplete PCM sample at the HTTP segment boundary cannot consume the next segment")
    func incompleteSegmentDoesNotCarryIntoAnotherRequest() async {
        let transport = RecordingStreamTransport(chunks: [Data([0x00, 0x01, 0x02])])
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: .init(region: "westeurope", apiKey: Secret("test-only")),
            transport: transport
        )
        let text = String(repeating: "Frase longa PT-PT. ", count: 260)
        #expect(AzureSpeechPortugalTextSegmenter.segments(for: text).count > 1)
        await #expect(throws: LumiereError.self) {
            for try await _ in provider.synthesize(text, voice: nil, locale: "pt-PT") {}
        }
        // The odd final byte in the first utterance must not trigger another HTTP request.
        #expect(transport.requests.count == 1)
    }

    @Test("total Azure TTS ceiling accepts 12,000 scalars and rejects excess before transport without truncation")
    func totalCeilingRejectsExcessBeforeTransport() async throws {
        let atLimit = String(repeating: "a", count: AzureSpeechPortugalTextSegmenter.maxTotalScalarCount)
        let accepted = try AzureSpeechPortugalTextSegmenter.validatedSegments(for: atLimit)
        #expect(accepted.count <= AzureSpeechPortugalTextSegmenter.maxSegmentCount)
        #expect(accepted.allSatisfy {
            $0.unicodeScalars.count <= AzureSpeechPortugalTextSegmenter.longTextChunkScalarLimit
        })

        let overLimit = atLimit + "a"
        #expect(throws: AzureSpeechPortugalTextSegmenter.SegmentationError.totalTooLong(
            scalarCount: AzureSpeechPortugalTextSegmenter.maxTotalScalarCount + 1,
            limit: AzureSpeechPortugalTextSegmenter.maxTotalScalarCount
        )) {
            try AzureSpeechPortugalTextSegmenter.validatedSegments(for: overLimit)
        }

        let transport = SequencedStreamTransport()
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: .init(region: "westeurope", apiKey: Secret("test-only")),
            transport: transport
        )
        do {
            for try await _ in provider.synthesize(overLimit, voice: nil, locale: "pt-PT") {}
            Issue.record("Expected whole-utterance ceiling rejection")
        } catch let error as LumiereError {
            let message = String(describing: error)
            #expect(message.contains("não foi truncado nem enviado"))
            #expect(message.contains("\(AzureSpeechPortugalTextSegmenter.maxTotalScalarCount)"))
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("segment-count ceiling rejects more than eight segments within the total scalar ceiling")
    func segmentCountCeilingRejectsBeforeTransport() async {
        // Nine sentence blocks: inside 12,000 scalars in total, but the
        // natural boundaries produce nine segments.
        let block = String(repeating: "a", count: 1_298) + ". "
        let text = String(repeating: block, count: 9)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(text.unicodeScalars.count <= AzureSpeechPortugalTextSegmenter.maxTotalScalarCount)
        #expect(AzureSpeechPortugalTextSegmenter.segments(for: text).count == 9)
        #expect(throws: AzureSpeechPortugalTextSegmenter.SegmentationError.tooManySegments(
            count: 9,
            limit: AzureSpeechPortugalTextSegmenter.maxSegmentCount
        )) {
            try AzureSpeechPortugalTextSegmenter.validatedSegments(for: text)
        }

        let transport = SequencedStreamTransport()
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: .init(region: "westeurope", apiKey: Secret("test-only")),
            transport: transport
        )
        await #expect(throws: LumiereError.self) {
            for try await _ in provider.synthesize(text, voice: nil, locale: "pt-PT") {}
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("grapheme larger than the chunk target stays intact; larger than one request is rejected before transport")
    func oversizedGraphemeIsNeverSplit() async throws {
        // One grapheme cluster: base letter plus 2,000 combining marks.
        let grapheme = "a" + String(repeating: "\u{0301}", count: 2_000)
        #expect(grapheme.count == 1)
        #expect(grapheme.unicodeScalars.count > AzureSpeechPortugalTextSegmenter.longTextChunkScalarLimit)

        let text = grapheme + " " + String(repeating: "b", count: 2_500)
        let segments = try AzureSpeechPortugalTextSegmenter.validatedSegments(for: text)
        #expect(segments.first == grapheme)
        #expect(segments.dropFirst().allSatisfy {
            $0.unicodeScalars.count <= AzureSpeechPortugalTextSegmenter.longTextChunkScalarLimit
        })

        // The same indivisible grapheme beyond the single-request limit is
        // rejected whole, before transport, rather than split or truncated.
        let hugeGrapheme = "a" + String(repeating: "\u{0301}", count: 4_000)
        let hugeText = hugeGrapheme + " " + String(repeating: "b", count: 500)
        #expect(throws: AzureSpeechPortugalTextSegmenter.SegmentationError.segmentTooLong(
            scalarCount: hugeGrapheme.unicodeScalars.count,
            limit: AzureSpeechPortugalConfiguration.maxInputCharacters
        )) {
            try AzureSpeechPortugalTextSegmenter.validatedSegments(for: hugeText)
        }

        let transport = SequencedStreamTransport()
        let provider = AzureSpeechPortugalTTSProvider(
            configuration: .init(region: "westeurope", apiKey: Secret("test-only")),
            transport: transport
        )
        await #expect(throws: LumiereError.self) {
            for try await _ in provider.synthesize(hugeText, voice: nil, locale: "pt-PT") {}
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("capability policy enforces opt-in, validated endpoint/voice, and allowed locales (PT-PT/EN/ES/FR, never PT-BR)")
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

        for locale in ["pt-PT", "en-GB", "en-US", "es-ES", "fr-FR"] {
            let allowed = VoiceAndVisionCapabilityPolicy.evaluate(
                .textToSpeech,
                context: ModalityEvaluationContext(
                    provider: .azureSpeechPortugalTTS,
                    userOptedIn: true,
                    endpointValidated: true,
                    modelValidated: true,
                    locale: locale
                )
            )
            #expect(allowed.isAllowed)
        }
    }
}
