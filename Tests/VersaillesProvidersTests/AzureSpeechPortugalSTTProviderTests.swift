import Foundation
import Testing
import VersaillesCore
@testable import VersaillesProviders

private final class RecordingSTTTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [HTTPRequest] = []
    private let response: HTTPResponse
    private let errorToThrow: Error?

    init(
        statusCode: Int = 200,
        body: Data = Data(),
        headers: [String: String] = [:],
        error: Error? = nil
    ) {
        self.response = HTTPResponse(statusCode: statusCode, headers: headers, body: body)
        self.errorToThrow = error
    }

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock { _requests.append(request) }
        if let errorToThrow { throw errorToThrow }
        return response
    }

    func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private func makeSampleChunk(sampleRate: Double = 16_000, sampleCount: Int = 320) -> AudioChunk {
    var pcm = Data(capacity: sampleCount * 2)
    for idx in 0..<sampleCount {
        let sample = Int16((idx % 2 == 0) ? 1200 : -1200)
        pcm.append(UInt8(truncatingIfNeeded: sample))
        pcm.append(UInt8(truncatingIfNeeded: sample >> 8))
    }
    return AudioChunk(
        format: AudioFormat(sampleRate: sampleRate, channelCount: 1, encoding: .pcmInt16),
        data: pcm,
        hostTimeNanos: 0
    )
}

@Suite("Azure AI Speech Neural STT")
struct AzureSpeechPortugalSTTProviderTests {
    @Test("provider metadata and supportedLocales expose curated PT-PT/EN/ES/FR catalog")
    func metadataAndSupportedLocales() async {
        let provider = AzureSpeechPortugalSTTProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("test-key")),
            transport: RecordingSTTTransport()
        )
        #expect(provider.id == ProviderID(rawValue: "azure-speech-pt-stt"))
        #expect(provider.kind == .speechToText)
        #expect(provider.displayName == "Azure AI Speech (STT)")
        #expect(provider.capabilities == [.speechToText, .audioInput])
        #expect(await provider.supportedLocales() == ["pt-PT", "en-GB", "en-US", "es-ES", "fr-FR"])
    }

    @Test("pt-PT transcription succeeds with WAV body, Ocp-Apim-Subscription-Key header, and confidence")
    func ptPTTranscriptionSuccess() async throws {
        let json = """
        {
          "RecognitionStatus": "Success",
          "DisplayText": "  Olá, abre o calendário em Lisboa.  ",
          "NBest": [
            { "Display": "Olá, abre o calendário em Lisboa.", "Confidence": 0.94 }
          ]
        }
        """
        let transport = RecordingSTTTransport(statusCode: 200, body: Data(json.utf8))
        let provider = AzureSpeechPortugalSTTProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "WestEurope", apiKey: Secret("azure-stt-key-123")),
            transport: transport
        )
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
        let session = try await provider.makeSession(locale: "pt-PT", format: format)

        let collector = Task<[Transcript], Error> {
            var items: [Transcript] = []
            for try await transcript in session.transcripts {
                items.append(transcript)
            }
            return items
        }

        try await session.append(makeSampleChunk(sampleRate: 16_000, sampleCount: 160))
        try await session.finishInput()
        await session.cancel()

        let items = try await collector.value
        let final = try #require(items.first)
        #expect(items.count == 1)
        #expect(final.isFinal)
        #expect(final.text == "Olá, abre o calendário em Lisboa.")
        #expect(final.locale == "pt-PT")
        #expect(final.confidence == 0.94)
        #expect(final.providerID == "azure-speech-pt-stt")

        let req = try #require(transport.requests.first)
        #expect(req.method == "POST")
        #expect(req.url.absoluteString == "https://westeurope.stt.speech.microsoft.com/speech/recognition/conversation/cognitiveservices/v1?language=pt-PT&format=detailed")
        #expect(req.headers["Ocp-Apim-Subscription-Key"] == "azure-stt-key-123")
        #expect(req.headers["Content-Type"] == "audio/wav; codecs=audio/pcm; samplerate=16000")
        #expect(req.headers["Accept"] == "application/json")

        let body = try #require(req.body)
        #expect(body.count == 44 + 320)
        #expect(String(decoding: body.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: body[8..<12], as: UTF8.self) == "WAVE")
    }

    @Test("supports en-GB, en-US, es-ES, and fr-FR with exact language query parameter")
    func supportsMultilingualCatalog() async throws {
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
        for locale in ["en-GB", "en-US", "es-ES", "fr-FR"] {
            let json = #"{"RecognitionStatus":"Success","NBest":[{"Display":"Hello","Confidence":0.88}]}"#
            let transport = RecordingSTTTransport(statusCode: 200, body: Data(json.utf8))
            let provider = AzureSpeechPortugalSTTProvider(
                configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("key")),
                transport: transport
            )
            let session = try await provider.makeSession(locale: locale, format: format)
            let collector = Task<[Transcript], Error> {
                var items: [Transcript] = []
                for try await t in session.transcripts { items.append(t) }
                return items
            }
            try await session.append(makeSampleChunk())
            try await session.finishInput()
            await session.cancel()

            let items = try await collector.value
            #expect(items.first?.locale == locale)
            #expect(items.first?.text == "Hello")
            let req = try #require(transport.requests.first)
            #expect(req.url.absoluteString.contains("language=\(locale)&format=detailed"))
        }
    }

    @Test("strictly rejects pt-BR and unsupported locales with 0 network calls")
    func rejectsPtBRAndUnsupportedLocalesWithoutNetwork() async {
        let transport = RecordingSTTTransport()
        let provider = AzureSpeechPortugalSTTProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("key")),
            transport: transport
        )
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)

        for rejected in ["pt-BR", "pt_BR", "de-DE", "it-IT", ""] {
            do {
                _ = try await provider.makeSession(locale: rejected, format: format)
                Issue.record("Expected VersaillesError.unsupported for locale '\(rejected)'")
            } catch let error as VersaillesError {
                if case .unsupported = error {
                    // expected
                } else {
                    Issue.record("Expected .unsupported for '\(rejected)', got \(error)")
                }
            } catch {
                Issue.record("Unexpected error type for '\(rejected)': \(error)")
            }
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("rejects invalid regions (anti-SSRF) with 0 network calls")
    func rejectsInvalidRegionWithoutNetwork() async {
        let transport = RecordingSTTTransport()
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)

        for badRegion in ["", "a", "west.europe", "westeurope/evil", "westeurope@attacker.invalid", "-westeurope", "west europe"] {
            let provider = AzureSpeechPortugalSTTProvider(
                configuration: AzureSpeechPortugalConfiguration(region: badRegion, apiKey: Secret("key")),
                transport: transport
            )
            await #expect(throws: VersaillesError.self) {
                _ = try await provider.makeSession(locale: "pt-PT", format: format)
            }
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("NoMatch and timeout recognition statuses finish cleanly without throwing or emitting transcript")
    func handlesNoMatchCleanly() async throws {
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
        for status in ["NoMatch", "InitialSilenceTimeout", "BabbleTimeout"] {
            let json = #"{"RecognitionStatus":"\#(status)"}"#
            let transport = RecordingSTTTransport(statusCode: 200, body: Data(json.utf8))
            let provider = AzureSpeechPortugalSTTProvider(
                configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("key")),
                transport: transport
            )
            let session = try await provider.makeSession(locale: "pt-PT", format: format)
            let collector = Task<[Transcript], Error> {
                var items: [Transcript] = []
                for try await t in session.transcripts { items.append(t) }
                return items
            }
            try await session.append(makeSampleChunk())
            try await session.finishInput()
            await session.cancel()

            let items = try await collector.value
            #expect(items.isEmpty)
            #expect(transport.requests.count == 1)
        }
    }

    @Test func incompatiblePCMIsRejectedBeforeCaptureOrNetwork() async {
        let transport = RecordingSTTTransport()
        let provider = AzureSpeechPortugalSTTProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("test-only")),
            transport: transport)
        for format in [
            AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmFloat32),
            AudioFormat(sampleRate: 16_000, channelCount: 2, encoding: .pcmInt16),
            AudioFormat(sampleRate: 48_000, channelCount: 1, encoding: .pcmInt16)
        ] {
            await #expect(throws: VersaillesError.self) {
                _ = try await provider.makeSession(locale: "pt-PT", format: format)
            }
        }
        #expect(transport.requests.isEmpty)
    }

    @Test("empty audio finishes cleanly with 0 network calls")
    func emptyAudioMakesNoNetworkCall() async throws {
        let transport = RecordingSTTTransport()
        let provider = AzureSpeechPortugalSTTProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("key")),
            transport: transport
        )
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
        let session = try await provider.makeSession(locale: "pt-PT", format: format)

        try await session.finishInput()
        await session.cancel()
        #expect(transport.requests.isEmpty)
    }

    @Test("maps HTTP 401, 403, and 429 errors in PT-PT without leaking the subscription key")
    func mapsHTTPErrorsSafely() async throws {
        let secret = "super-secret-azure-stt-key-98765"
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)

        for status in [401, 403, 429, 503] {
            let transport = RecordingSTTTransport(statusCode: status, body: Data("error \(secret)".utf8))
            let provider = AzureSpeechPortugalSTTProvider(
                configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret(secret)),
                transport: transport
            )
            let session = try await provider.makeSession(locale: "pt-PT", format: format)
            try await session.append(makeSampleChunk())

            do {
                try await session.finishInput()
                Issue.record("Expected HTTP \(status) error")
            } catch let error as VersaillesError {
                let text = String(describing: error)
                #expect(!text.contains(secret))
                #expect(text.contains("\(status)"))
            }
            await session.cancel()
        }
    }

    @Test("cancel closes transcript stream and rejects subsequent append and finishInput")
    func cancelStopsSession() async throws {
        let transport = RecordingSTTTransport()
        let provider = AzureSpeechPortugalSTTProvider(
            configuration: AzureSpeechPortugalConfiguration(region: "westeurope", apiKey: Secret("key")),
            transport: transport
        )
        let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
        let session = try await provider.makeSession(locale: "pt-PT", format: format)

        try await session.append(makeSampleChunk())
        await session.cancel()

        var received: [Transcript] = []
        for try await t in session.transcripts {
            received.append(t)
        }
        #expect(received.isEmpty)

        await #expect(throws: VersaillesError.self) {
            try await session.append(makeSampleChunk())
        }
        await #expect(throws: VersaillesError.self) {
            try await session.finishInput()
        }
        #expect(transport.requests.isEmpty)
    }
}
