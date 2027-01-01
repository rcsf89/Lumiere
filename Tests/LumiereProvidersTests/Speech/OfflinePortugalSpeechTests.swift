import Foundation
import Testing
import LumiereCore
@testable import LumiereProviders

@Suite("Offline Portuguese transcription, no hardware or network")
struct OfflinePortugalSpeechTests {
    private actor Decoder: OfflinePortugalDecoder {
        var received: [Data] = []
        var prepares = 0

        func prepare() async throws { prepares += 1 }
        func transcribe(pcm16: Data) async throws -> String {
            received.append(pcm16)
            return "  abre o ficheiro  "
        }
    }

    /// A marker in PCM selects fixture text, not real speech recognition.
    /// No microphone, model, UI automation, session credentials or network.
    private struct MarkerDecoder: OfflinePortugalDecoder {
        func prepare() async throws {}
        func transcribe(pcm16: Data) async throws -> String {
            guard pcm16 == Data([0, 64, 0, 32]) else { throw LumiereError.invalidInput("Marcador inválido.") }
            return "Continua o vídeo"
        }
    }

    @Test func portugalMarkerToDryRunPreviewNeverUsesARealActuator() async throws {
        let provider = OfflinePortugalSpeechProvider(decoder: MarkerDecoder())
        let session = try await provider.makeSession(locale: "pt-PT", format: OfflinePortugalSpeechProvider.format)
        try await session.append(chunk(Data([0, 64, 0, 32])))
        try await session.finishInput()
        await session.cancel()
        var results = session.transcripts.makeAsyncIterator()
        let received = try await results.next()
        let words = try #require(received)
        #expect(words.locale == "pt-PT" && words.isFinal)
        let decision = FastPathEngine().evaluate(transcript: words, sessionOpen: true, snapshot: nil, lastActionLine: nil)
        // The only sink is this in-memory list. The executable input layer is not linked here.
        var preview: [String] = []
        if decision.addressed && decision.route != .ignore { preview.append(words.text) }
        #expect(preview == ["Continua o vídeo"])
        let end = try await results.next()
        #expect(end == nil)
    }

    private actor HeldDecoder: OfflinePortugalDecoder {
        let began: AsyncStream<Void>.Continuation
        let release: AsyncStream<Void>
        init(began: AsyncStream<Void>.Continuation, release: AsyncStream<Void>) {
            self.began = began; self.release = release
        }
        func prepare() async throws {}
        func transcribe(pcm16: Data) async throws -> String {
            began.yield(())
            for await _ in release { break }
            // Deliberately still returns text even if cancelled.
            return "esta frase nunca deve ser publicada"
        }
    }

    private func chunk(_ data: Data) -> AudioChunk {
        AudioChunk(format: OfflinePortugalSpeechProvider.format, data: data, hostTimeNanos: 0)
    }

    private struct Languages: MultilingualLocalDecoder {
        func prepare() async throws {}
        func transcribe(pcm16: Data) async throws -> String { "unexpected" }
        func transcribe(pcm16: Data, language: LocalSpeechLocale) async throws -> String { language.rawValue }
    }

    @Test func sevenLocalLanguagesStayIndependent() async throws {
        let provider = OfflinePortugalSpeechProvider(decoder: Languages())
        let tags = ["pt-PT", "en-US", "es-ES", "fr-FR", "de-DE", "ja-JP", "zh-CN"]
        #expect(await provider.supportedLocales() == tags)
        for tag in tags {
            let session = try await provider.makeSession(locale: tag, format: OfflinePortugalSpeechProvider.format)
            try await session.append(chunk(Data([1, 0])))
            try await session.finishInput()
            var iterator = session.transcripts.makeAsyncIterator()
            let final = try await iterator.next()
            #expect(final?.locale == tag && final?.text == tag)
            await session.cancel()
        }
        #expect(LocalSpeechLocale(tag: "pt-BR") == nil)
    }

    @Test func multilingualPreparationSelectsTheLocaleBeforeCreatingSession() async throws {
        actor LanguagePrepared: MultilingualLocalDecoder {
            var prepared: [LocalSpeechLocale] = []
            func prepare() async throws { throw VoiceInputFailureReason.selectionInvalid.error }
            func prepare(language: LocalSpeechLocale) async throws { prepared.append(language) }
            func transcribe(pcm16: Data) async throws -> String { throw VoiceInputFailureReason.languageUnsupported.error }
            func transcribe(pcm16: Data, language: LocalSpeechLocale) async throws -> String {
                guard prepared.last == language else { throw VoiceInputFailureReason.modelPreparationFailed.error }
                return language.rawValue
            }
        }
        let decoder = LanguagePrepared(), provider = OfflinePortugalSpeechProvider(decoder: decoder)
        for language in LocalSpeechLocale.allCases {
            let session = try await provider.makeSession(locale: language.rawValue, format: OfflinePortugalSpeechProvider.format)
            #expect(await decoder.prepared.last == language)
            await session.cancel()
        }
        #expect(await decoder.prepared == LocalSpeechLocale.allCases)
        await #expect(throws: VoiceInputFailureReason.languageUnsupported.error) {
            _ = try await provider.makeSession(locale: "pt-BR", format: OfflinePortugalSpeechProvider.format)
        }
        #expect(await decoder.prepared == LocalSpeechLocale.allCases)
    }

    @Test func deadlineDoesNotJoinUnresponsiveRecognizer() async {
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        await #expect(throws: LumiereError.self) {
            try await SpeechDeadline.run(.milliseconds(20)) {
                for await _ in gate.stream {}
                return "late"
            }
        }
    }

    @Test func noDecoderDoesNotCreateACapturingSession() async {
        let stt = OfflinePortugalSpeechProvider()
        #expect(await stt.supportedLocales().isEmpty)
        await #expect(throws: LumiereError.self) {
            _ = try await stt.makeSession(locale: "pt-PT", format: OfflinePortugalSpeechProvider.format)
        }
    }

    @Test func closedFailureReasonsSurvivePreparationWithoutDecoderDiagnostics() async {
        struct Failing: OfflinePortugalDecoder {
            let failure: LumiereError
            func prepare() async throws { throw failure }
            func transcribe(pcm16: Data) async throws -> String { "" }
        }
        let format = OfflinePortugalSpeechProvider.format
        for reason in [VoiceInputFailureReason.engineMissing, .modelUnavailable, .selectionInvalid] {
            let provider = OfflinePortugalSpeechProvider(unavailableReason: reason)
            await #expect(throws: reason.error) {
                _ = try await provider.makeSession(locale: "pt-PT", format: format)
            }
        }
        for reason in [VoiceInputFailureReason.modelUnavailable, .engineBusy] {
            let provider = OfflinePortugalSpeechProvider(decoder: Failing(failure: reason.error))
            await #expect(throws: reason.error) {
                _ = try await provider.makeSession(locale: "pt-PT", format: format)
            }
        }
        let provider = OfflinePortugalSpeechProvider(decoder: Failing(failure: .providerUnavailable("C:\\private\\model secret")))
        await #expect(throws: VoiceInputFailureReason.modelPreparationFailed.error) {
            _ = try await provider.makeSession(locale: "pt-PT", format: format)
        }
    }

    @Test func exactLocaleAndPCMFormatBeforePrepare() async {
        let decoder = Decoder(), format = OfflinePortugalSpeechProvider.format
        let stt = OfflinePortugalSpeechProvider(decoder: decoder)
        #expect(await stt.supportedLocales() == ["pt-PT"])
        for locale in ["pt", "pt-BR", "en-US"] {
            await #expect(throws: LumiereError.self) { _ = try await stt.makeSession(locale: locale, format: format) }
        }
        await #expect(throws: LumiereError.self) {
            _ = try await stt.makeSession(locale: "pt-PT", format: .init(sampleRate: 44_100, channelCount: 2, encoding: .pcmFloat32))
        }
        #expect(await decoder.prepares == 0)
    }

    @Test func completeUtterancesAreIndependentAndHaveNoAlternativeLocale() async throws {
        let decoder = Decoder(), stt = OfflinePortugalSpeechProvider(decoder: decoder)
        let session = try await stt.makeSession(locale: "PT_pt", format: OfflinePortugalSpeechProvider.format)
        var finals = session.transcripts.makeAsyncIterator()
        try await session.finishInput()
        try await session.append(chunk(Data([1, 0]))); try await session.append(chunk(Data([2, 0])))
        try await session.finishInput()
        let first = try await finals.next()
        #expect(first?.text == "abre o ficheiro"); #expect(first?.isFinal == true)
        #expect(first?.locale == "pt-PT"); #expect(first?.providerID == stt.id.rawValue)
        try await session.append(chunk(Data([3, 0]))); try await session.finishInput()
        let next = try await finals.next()
        #expect(next != nil && first?.id != next?.id)
        #expect(await decoder.received == [Data([1, 0, 2, 0]), Data([3, 0])])
        await session.cancel()
        let end = try await finals.next(); #expect(end == nil)
    }

    @Test func refuseInvalidAudioRatherThanDecodePartialRequests() async throws {
        for invalid in [Data([2]), Data(repeating: 0, count: OfflinePortugalSpeechProvider.maxBytes)] {
            let decoder = Decoder(), stt = OfflinePortugalSpeechProvider(decoder: decoder)
            let session = try await stt.makeSession(locale: "pt-PT", format: OfflinePortugalSpeechProvider.format)
            try await session.append(chunk(Data([1, 0])))
            await #expect(throws: LumiereError.self) { try await session.append(chunk(invalid)) }
            await #expect(throws: LumiereError.cancelled) { try await session.finishInput() }
            #expect(await decoder.received.isEmpty)
        }
    }

    @Test func cancellationCannotPublishLateWords() async throws {
        let entered = AsyncStream<Void>.makeStream(), gate = AsyncStream<Void>.makeStream()
        let model = HeldDecoder(began: entered.continuation, release: gate.stream)
        let session = try await OfflinePortugalSpeechProvider(decoder: model)
            .makeSession(locale: "pt-PT", format: OfflinePortugalSpeechProvider.format)
        try await session.append(chunk(Data([1, 0])))
        let finish = Task { try await session.finishInput() }
        var arrivals = entered.stream.makeAsyncIterator()
        _ = await arrivals.next()
        await session.cancel()
        gate.continuation.finish(); entered.continuation.finish()
        await #expect(throws: LumiereError.cancelled) { try await finish.value }
        var output = session.transcripts.makeAsyncIterator()
        let next = try await output.next(); #expect(next == nil)
    }
}
