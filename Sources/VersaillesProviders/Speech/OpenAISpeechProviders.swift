import Foundation
import VersaillesCore

/// Shared configuration for the OpenAI-compatible cloud speech providers.
public struct OpenAISpeechConfiguration: Sendable {
    /// API root, e.g. `https://api.openai.com` (no trailing `/v1` needed).
    public var baseURL: URL
    /// Bearer credential, if the endpoint requires one.
    public var apiKey: Secret?
    /// Speech-to-text model name (multipart `model` field).
    public var sttModel: String
    /// Text-to-speech model name (JSON `model` field).
    public var ttsModel: String
    /// Voice used when the caller does not pick one (`voice` field).
    public var defaultVoice: String
    /// TTS `response_format`; `pcm` keeps chunks as raw PCM16 for `AudioOutput`.
    public var ttsResponseFormat: String
    /// Sample rate of raw PCM TTS responses (OpenAI `pcm` is 24 kHz mono).
    public var ttsSampleRate: Int
    /// Locales advertised by STT sessions created from this configuration.
    public var sttLocales: [String]
    /// Optional recognition hint (`prompt` field) passed to OpenAI-compatible transcriptions.
    public var sttPrompt: String?

    public init(
        baseURL: URL = URL(string: "https://api.openai.com") ?? URL(fileURLWithPath: "/"),
        apiKey: Secret? = nil,
        sttModel: String = "whisper-1",
        ttsModel: String = "tts-1",
        defaultVoice: String = "alloy",
        ttsResponseFormat: String = "pcm",
        ttsSampleRate: Int = 24_000,
        sttLocales: [String] = ["pt-PT", "pt-BR", "en-US"],
        sttPrompt: String? = nil
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.sttModel = sttModel
        self.ttsModel = ttsModel
        self.defaultVoice = defaultVoice
        self.ttsResponseFormat = ttsResponseFormat
        self.ttsSampleRate = ttsSampleRate
        self.sttLocales = sttLocales
        self.sttPrompt = sttPrompt
    }

    /// Builds a configuration from a frozen ``ProviderConfig`` plus its secret.
    public init(config: ProviderConfig, apiKey: Secret? = nil) {
        let prompt = config.options["prompt"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            baseURL: config.baseURL ?? URL(string: "https://api.openai.com") ?? URL(fileURLWithPath: "/"),
            apiKey: apiKey,
            sttModel: config.kind == .speechToText ? config.model : "whisper-1",
            ttsModel: config.kind == .textToSpeech ? config.model : "tts-1",
            defaultVoice: config.options["voice"] ?? "alloy",
            ttsResponseFormat: config.options["responseFormat"] ?? "pcm",
            ttsSampleRate: Int(config.options["sampleRate"] ?? "") ?? 24_000,
            sttLocales: config.options["locales"].map { $0.split(separator: ",").map(String.init) } ?? ["pt-PT", "pt-BR", "en-US"],
            sttPrompt: (prompt?.isEmpty == false) ? prompt : nil
        )
    }

    func appendingPath(_ path: String) -> URL {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return URL(string: base + "/" + clean) ?? baseURL
    }

    func authorizationHeader() -> [String: String] {
        guard let apiKey else { return [:] }
        return ["Authorization": "Bearer \(apiKey.reveal())"]
    }
}

/// Maps an HTTP response onto the frozen error contract without leaking bodies.
enum SpeechHTTPError {
    static func check(_ response: HTTPResponse) throws {
        guard (200..<300).contains(response.statusCode) else {
            let preview = String(data: response.body, encoding: .utf8) ?? ""
            throw VersaillesError.http(status: response.statusCode, bodyPreview: Redactor.httpBodyPreview(preview))
        }
    }
}

/// File-upload speech-to-text over an OpenAI-compatible `/v1/audio/transcriptions` endpoint.
///
/// Audio is buffered per utterance and sent as one WAV multipart upload on
/// `finishInput()`, emitting a single final transcript. The endpoint has no
/// streaming mode in this contract, so the provider does not advertise
/// `streamingSpeechToText`.
public final class OpenAISpeechToTextProvider: SpeechToTextProvider, @unchecked Sendable {
    public let id: ProviderID
    public let kind = ProviderKind.speechToText
    public let displayName: String
    public let capabilities: Set<Capability> = [.speechToText, .audioInput]

    private let configuration: OpenAISpeechConfiguration
    private let transport: any HTTPTransport

    public init(
        id: ProviderID = ProviderID(rawValue: "openai-stt"),
        displayName: String = "OpenAI-compatible Speech-to-Text (BYOK)",
        configuration: OpenAISpeechConfiguration,
        transport: any HTTPTransport
    ) {
        self.id = id
        self.displayName = displayName
        self.configuration = configuration
        self.transport = transport
    }

    /// Convenience initializer driven by a ``ProviderConfig``.
    public convenience init(config: ProviderConfig, apiKey: Secret?, transport: any HTTPTransport) {
        self.init(
            id: config.id,
            displayName: "OpenAI-compatible Speech-to-Text (BYOK)",
            configuration: OpenAISpeechConfiguration(config: config, apiKey: apiKey),
            transport: transport
        )
    }

    public func supportedLocales() async -> [String] {
        configuration.sttLocales
    }

    public func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
        let normalized = locale.replacingOccurrences(of: "_", with: "-").lowercased()
        guard configuration.sttLocales.contains(where: {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-").lowercased() == normalized
        }) else { throw VersaillesError.unsupported("O reconhecedor não está configurado para este idioma.") }
        guard !configuration.sttModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let endpoint = Self.transcriptionURL(configuration.baseURL) else {
            throw VersaillesError.providerUnavailable("Configura o endereço e o modelo de transcrição antes de abrir o microfone.")
        }
        guard format.sampleRate.isFinite, (8000...192000).contains(format.sampleRate),
              format.sampleRate.rounded() == format.sampleRate, (1...8).contains(format.channelCount) else {
            throw VersaillesError.invalidInput("O formato do som não é compatível.")
        }
        return OpenAISpeechToTextSession(
            endpoint: endpoint, providerID: id.rawValue,
            locale: Self.languageCode(for: locale),
            displayLocale: locale,
            expectedFormat: format,
            configuration: configuration,
            transport: transport
        )
    }

    // Accept an API root or its versioned base, retaining vendor path prefixes.
    // Never insert credentials, query strings, a default host, or a second /v1.
    static func transcriptionURL(_ base: URL) -> URL? {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        let scheme = parts.scheme?.lowercased()
        guard scheme == "https" || (scheme == "http" && ["127.0.0.1", "::1", "[::1]"].contains(host)) else { return nil }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if !path.hasSuffix("/v1") { path += "/v1" }
        parts.percentEncodedPath = path + "/audio/transcriptions"
        return parts.url
    }

    /// OpenAI expects an ISO-639-1 language (`pt`), not a BCP-47 tag (`pt-BR`).
    /// Accepts `_` separators too (`pt_BR` → `pt`).
    static func languageCode(for locale: String) -> String {
        let normalized = locale.replacingOccurrences(of: "_", with: "-")
        let primary = normalized.split(separator: "-").first.map(String.init) ?? normalized
        return primary.lowercased()
    }
}

/// One buffering STT session for the file-upload endpoint.
public final class OpenAISpeechToTextSession: SpeechToTextSession, @unchecked Sendable {
    private struct State {
        var chunks: [AudioChunk] = []
        var byteCount = 0
        var finishing = false
        var upload: Task<HTTPResponse, Error>?
        var cancelled = false
        var utteranceID = UUID()
        var startedAt = Date()
    }

    private let lock = NSLock()
    private var state = State()

    private func withState<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
    private let endpoint: URL
    private let providerID: String
    private let locale: String
    private let displayLocale: String
    private let expectedFormat: AudioFormat
    private let configuration: OpenAISpeechConfiguration
    private let transport: any HTTPTransport
    private let (stream, continuation) = AsyncThrowingStream<Transcript, Error>.makeStream(bufferingPolicy: .bufferingOldest(64))

    /// Transcript updates for this session (single session-owned stream).
    public var transcripts: AsyncThrowingStream<Transcript, Error> { stream }

    init(
        endpoint: URL,
        providerID: String,
        locale: String,
        displayLocale: String,
        expectedFormat: AudioFormat,
        configuration: OpenAISpeechConfiguration,
        transport: any HTTPTransport
    ) {
        self.endpoint = endpoint
        self.providerID = providerID
        self.locale = locale
        self.displayLocale = displayLocale
        self.expectedFormat = expectedFormat
        self.configuration = configuration
        self.transport = transport
    }

    public func append(_ chunk: AudioChunk) async throws {
        // Validate against the session's expected format (achado 7): a
        // mismatched chunk would otherwise be silently dropped by the WAV
        // encoder, corrupting the utterance without any signal.
        guard chunk.format == expectedFormat else {
            throw VersaillesError.invalidInput(
                "Audio chunk format \(chunk.format) does not match session format \(expectedFormat)"
            )
        }
        try withState { state in
            guard !state.cancelled else { throw VersaillesError.invalidInput("Speech session is cancelled") }
            guard !chunk.data.isEmpty else { return }
            let frameBytes = expectedFormat.channelCount * (expectedFormat.encoding == .pcmInt16 ? 2 : 4)
            let limit = min(16 * 1024 * 1024, 30 * Int(expectedFormat.sampleRate) * frameBytes)
            guard chunk.data.count.isMultiple(of: frameBytes), chunk.data.count <= limit - state.byteCount,
                  state.chunks.count < 8192 else {
                state.chunks.removeAll()
                state.byteCount = 0
                state.cancelled = true
                state.upload?.cancel()
                throw VersaillesError.invalidInput("A gravação é inválida ou demasiado longa. O pedido foi descartado por inteiro.")
            }
            // Silence from a muted/disconnected device must not consume the
            // utterance budget or trigger an empty remote request on release.
            if state.chunks.isEmpty, SpeechPCMSilence.isSilent(chunk) { return }
            state.byteCount += chunk.data.count
            state.chunks.append(chunk)
        }
    }

    /// Uploads the buffered utterance and only returns after yielding the
    /// final transcript to `transcripts` (or returning cleanly with no final
    /// when no audio was buffered or the server returned empty text) —
    /// contract #2 guarantee.
    public func finishInput() async throws {
        let snapshot: (chunks: [AudioChunk], utteranceID: UUID, startedAt: Date) = try withState { state in
            guard !state.cancelled else { throw VersaillesError.invalidInput("Speech session is cancelled") }
            guard !state.finishing else { throw VersaillesError.providerUnavailable("Já está a decorrer uma transcrição.") }
            state.finishing = true
            let snapshot = (chunks: state.chunks, utteranceID: state.utteranceID, startedAt: state.startedAt)
            state.chunks = []
            state.byteCount = 0
            state.utteranceID = UUID()
            state.startedAt = Date()
            return snapshot
        }
        defer { withState { $0.finishing = false; $0.upload = nil } }
        try Task.checkCancellation()
        let chunks = snapshot.chunks
        let utteranceID = snapshot.utteranceID
        let startedAt = snapshot.startedAt
        guard !chunks.isEmpty else { return }

        guard let wav = WAVEncoder.wav(from: chunks) else {
            throw VersaillesError.invalidInput("No audio to transcribe")
        }
        let boundary = MultipartFormData.makeBoundary()
        var parts: [MultipartFormData.Part] = [
            MultipartFormData.Part(name: "file", value: wav, filename: "audio.wav", contentType: "audio/wav"),
            MultipartFormData.Part(name: "model", value: Data(configuration.sttModel.utf8)),
            MultipartFormData.Part(name: "language", value: Data(locale.utf8)),
            MultipartFormData.Part(name: "response_format", value: Data("json".utf8)),
        ]
        // The wire protocol accepts "pt", not a region. A short orthographic hint
        // distinguishes Portugal without assuming a vendor-specific dialect field.
        // This is a hint, not a guarantee of the recognizer's regional accuracy.
        let portugal = displayLocale.replacingOccurrences(of: "_", with: "-").lowercased() == "pt-pt"
        let hint = portugal ? "Português de Portugal: ecrã, ficheiro, separador, rato, telemóvel." : nil
        let prompt = [hint, configuration.sttPrompt].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        if !prompt.isEmpty {
            parts.append(MultipartFormData.Part(name: "prompt", value: Data(prompt.utf8)))
        }
        var headers = configuration.authorizationHeader()
        headers["Content-Type"] = "multipart/form-data; boundary=\(boundary)"
        let request = HTTPRequest(
            url: endpoint,
            method: "POST",
            headers: headers,
            body: MultipartFormData.body(parts: parts, boundary: boundary)
        )

        let pending: Task<HTTPResponse, Error> = try withState { state in
            guard !state.cancelled else { throw VersaillesError.cancelled }
            let task = Task { [transport] in
                try Task.checkCancellation()
                return try await transport.send(request)
            }
            state.upload = task
            return task
        }
        let response: HTTPResponse
        do {
            response = try await withTaskCancellationHandler(operation: { try await pending.value },
                                                              onCancel: { pending.cancel() })
            try Task.checkCancellation()
            guard !pending.isCancelled, !withState({ $0.cancelled }) else { throw VersaillesError.cancelled }
        } catch is CancellationError {
            throw VersaillesError.cancelled
        } catch let error as VersaillesError {
            throw error
        } catch {
            throw VersaillesError.network(String(describing: error))
        }
        guard (200..<300).contains(response.statusCode) else {
            // Some services echo user speech or credentials in error bodies.
            throw VersaillesError.http(status: response.statusCode, bodyPreview: "")
        }
        guard response.body.count <= 256 * 1024 else { throw VersaillesError.decoding("A resposta do serviço de voz é demasiado longa.") }

        let text = try Self.parseText(from: response.body)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 16_384 else { throw VersaillesError.invalidInput("A transcrição é demasiado longa.") }
        guard !trimmed.isEmpty else { return }
        let transcript = Transcript(
            id: utteranceID,
            text: trimmed,
            isFinal: true,
            locale: Self.bcp47Locale(displayLocale),
            confidence: nil,
            startedAt: startedAt,
            updatedAt: Date(),
            providerID: providerID
        )
        try withState { state in
            guard !state.cancelled, !Task.isCancelled else { throw VersaillesError.cancelled }
            switch continuation.yield(transcript) {
            case .enqueued: break
            case .terminated: throw VersaillesError.cancelled
            default: throw VersaillesError.providerUnavailable("Não foi possível entregar a transcrição em segurança.")
            }
        }
    }

    public func cancel() async {
        withState { state in
            state.cancelled = true
            state.upload?.cancel()
            state.byteCount = 0
            state.chunks = []
        }
        continuation.finish()
    }

    static func parseText(from body: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: body),
              let dict = object as? [String: Any],
              let text = dict["text"] as? String
        else {
            throw VersaillesError.decoding("Transcription response has no text field")
        }
        return text
    }

    static func bcp47Locale(_ displayLocale: String) -> String {
        let parts = displayLocale.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard parts.count == 2 else { return displayLocale }
        return "\(parts[0].lowercased())-\(parts[1].uppercased())"
    }
}

/// Streaming text-to-speech over an OpenAI-compatible `/v1/audio/speech` endpoint.
///
/// Requests raw `pcm` when configured so streamed bytes map directly onto
/// contract ``AudioChunk`` values (mono PCM16); cancelling consumption ends
/// the transport stream.
public final class OpenAISpeechTextToSpeechProvider: TextToSpeechProvider, @unchecked Sendable {
    public let id: ProviderID
    public let kind = ProviderKind.textToSpeech
    public let displayName: String
    public let capabilities: Set<Capability> = [.textToSpeech, .streamingOutput]

    private let configuration: OpenAISpeechConfiguration
    private let transport: any HTTPTransport

    public init(
        id: ProviderID = ProviderID(rawValue: "openai-tts"),
        displayName: String = "OpenAI-compatible Text-to-Speech (BYOK)",
        configuration: OpenAISpeechConfiguration,
        transport: any HTTPTransport
    ) {
        self.id = id
        self.displayName = displayName
        self.configuration = configuration
        self.transport = transport
    }

    /// Convenience initializer driven by a ``ProviderConfig``.
    public convenience init(config: ProviderConfig, apiKey: Secret?, transport: any HTTPTransport) {
        self.init(
            id: config.id,
            displayName: "OpenAI-compatible Text-to-Speech (BYOK)",
            configuration: OpenAISpeechConfiguration(config: config, apiKey: apiKey),
            transport: transport
        )
    }

    public func synthesize(_ text: String, voice: String?, locale: String) -> AsyncThrowingStream<AudioChunk, Error> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let configuration = self.configuration
        let transport = self.transport
        return AsyncThrowingStream<AudioChunk, Error> { continuation in
            guard !trimmed.isEmpty else {
                continuation.finish()
                return
            }
            var payload: [String: Any] = [
                "model": configuration.ttsModel,
                "input": trimmed,
                "voice": voice ?? configuration.defaultVoice,
                "response_format": configuration.ttsResponseFormat,
            ]
            if configuration.ttsResponseFormat == "pcm" {
                payload["speed"] = 1.0
            }
            guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
                continuation.finish(throwing: VersaillesError.invalidInput("Could not encode speech request"))
                return
            }
            var headers = configuration.authorizationHeader()
            headers["Content-Type"] = "application/json"
            headers["Accept"] = "audio/*"
            let request = HTTPRequest(
                url: configuration.appendingPath("v1/audio/speech"),
                method: "POST",
                headers: headers,
                body: body
            )
            let task = Task {
                do {
                    let sampleRate = Double(configuration.ttsSampleRate)
                    let chunkFormat = AudioFormat(sampleRate: sampleRate, channelCount: 1, encoding: .pcmInt16)
                    // PCM16 splits on odd byte counts would corrupt every
                    // downstream sample (achado 6 / Q1): hold the leftover
                    // byte and prepend it to the next network chunk, so
                    // every emitted chunk has an even byte count and the
                    // concatenation stays byte-exact.
                    var leftover: UInt8?
                    var samplesEmitted: UInt64 = 0
                    func emit(_ data: Data) {
                        guard !data.isEmpty else { return }
                        // Host time derived from accumulated audio duration
                        // (monotonic by construction), never from byte counts.
                        let hostTime = UInt64((Double(samplesEmitted) / sampleRate) * 1_000_000_000)
                        samplesEmitted += UInt64(data.count / 2)
                        continuation.yield(AudioChunk(format: chunkFormat, data: data, hostTimeNanos: hostTime))
                    }
                    for try await data in transport.stream(request) {
                        if Task.isCancelled { break }
                        guard !data.isEmpty else { continue }
                        var merged = Data()
                        if let pending = leftover { merged.append(pending) }
                        merged.append(data)
                        if merged.count % 2 == 1 {
                            leftover = merged.last
                            merged = merged.dropLast()
                        } else {
                            leftover = nil
                        }
                        emit(merged)
                    }
                    // A trailing odd byte cannot form a sample; drop it
                    // rather than emitting a corrupt half-sample (only
                    // possible with a malformed stream).
                    continuation.finish()
                } catch let error as VersaillesError {
                    continuation.finish(throwing: error)
                } catch {
                    if Task.isCancelled {
                        continuation.finish(throwing: VersaillesError.cancelled)
                    } else {
                        continuation.finish(throwing: VersaillesError.network(String(describing: error)))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
