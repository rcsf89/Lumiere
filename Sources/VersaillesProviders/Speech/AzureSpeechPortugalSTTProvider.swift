import Foundation
import VersaillesCore

/// Speech-to-text provider backed by Microsoft Azure AI Speech REST API
/// (compatible with the permanent Free F0 tier: 5 audio hours/month across
/// `pt-PT`, `en-GB`, `en-US`, `es-ES`, and `fr-FR`).
///
/// - Strictly accepts only curated ``AzureNeuralLanguage`` locales and explicitly
///   rejects `pt-BR` and unsupported locales before creating a session or sending
///   any network request.
/// - Validates the Azure region against strict host-safety rules (anti-SSRF).
/// - Buffers PCM audio per utterance, encodes it as WAV via ``WAVEncoder``, and
///   submits it on `finishInput()`.
/// - Never logs or exposes the `Ocp-Apim-Subscription-Key` in errors.
public struct AzureSpeechPortugalSTTProvider: SpeechToTextProvider, Sendable {
    public let id = ProviderID(rawValue: "azure-speech-pt-stt")
    public let kind = ProviderKind.speechToText
    public let displayName = "Azure AI Speech (STT)"
    public let capabilities: Set<Capability> = [.speechToText, .audioInput]

    private let configuration: AzureSpeechPortugalConfiguration
    private let transport: any HTTPTransport

    public init(configuration: AzureSpeechPortugalConfiguration, transport: any HTTPTransport) {
        self.configuration = configuration
        self.transport = transport
    }

    public init(config: ProviderConfig, apiKey: Secret?, transport: any HTTPTransport) {
        self.init(
            configuration: AzureSpeechPortugalConfiguration(config: config, apiKey: apiKey),
            transport: transport
        )
    }

    public func supportedLocales() async -> [String] {
        AzureNeuralLanguage.allCases.map(\.rawValue)
    }

    /// Resolves a caller-supplied BCP-47 locale strictly within ``AzureNeuralLanguage``.
    /// Rejects `pt-BR` and unknown locales by returning `nil`.
    public static func resolveLanguage(_ locale: String) -> AzureNeuralLanguage? {
        AzureNeuralLanguage.resolve(locale)
    }

    /// Builds the official HTTPS Azure AI Speech REST STT endpoint for a validated region and locale.
    /// Returns `nil` when `region` fails strict host-safety validation (anti-SSRF).
    public static func endpointURL(region: String, language: AzureNeuralLanguage) -> URL? {
        let normalizedRegion = region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard AzureSpeechPortugalConfiguration.isValidRegion(normalizedRegion) else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(normalizedRegion).stt.speech.microsoft.com"
        components.path = "/speech/recognition/conversation/cognitiveservices/v1"
        components.queryItems = [
            URLQueryItem(name: "language", value: language.rawValue),
            URLQueryItem(name: "format", value: "detailed"),
        ]
        return components.url
    }

    /// Maps Azure Speech HTTP status codes into safe, actionable PT-PT errors without leaking secrets.
    public static func mapHTTPError(status: Int) -> VersaillesError {
        switch status {
        case 401, 403:
            return .providerUnavailable(
                "Autenticação Azure AI Speech recusada (HTTP \(status)). Verifica a chave de subscrição e a região do recurso Speech."
            )
        case 429:
            return .providerUnavailable(
                "Limite de utilização do Azure AI Speech atingido (HTTP 429, ex. quota mensal gratuita F0 de 5 horas)."
            )
        case 400:
            return .invalidInput(
                "Pedido de reconhecimento rejeitado pelo Azure AI Speech (HTTP 400). Verifica o formato de áudio e o idioma."
            )
        default:
            return .providerUnavailable(
                "Serviço Azure AI Speech temporariamente indisponível (HTTP \(status))."
            )
        }
    }

    public func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
        guard let language = Self.resolveLanguage(locale) else {
            throw VersaillesError.unsupported(
                "Idioma '\(locale)' não suportado no Azure AI Speech STT do Lumière (suportados: pt-PT, en-GB, en-US, es-ES, fr-FR; nunca recorre a pt-BR)."
            )
        }

        guard let endpoint = Self.endpointURL(region: configuration.region, language: language) else {
            throw VersaillesError.invalidInput(
                "Região Azure Speech inválida ('\(configuration.region)'). Usa uma região oficial como 'westeurope'."
            )
        }

        guard let apiKey = configuration.apiKey?.reveal().trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            throw VersaillesError.providerUnavailable(
                "Falta a chave de API do Azure AI Speech. Configura a chave do plano F0 antes de iniciar o reconhecimento de voz."
            )
        }

        // This client submits the exact PCM contract requested by the Windows voice pipeline.
        // Do not label floating-point or multichannel samples as short-audio PCM.
        guard format.sampleRate == 16_000, format.channelCount == 1, format.encoding == .pcmInt16 else {
            throw VersaillesError.invalidInput("O formato do som não é compatível com o Azure AI Speech.")
        }

        return AzureSpeechPortugalSTTSession(
            endpoint: endpoint,
            providerID: id.rawValue,
            language: language,
            expectedFormat: format,
            apiKey: Secret(apiKey),
            userAgent: configuration.userAgent,
            transport: transport
        )
    }
}

/// One buffering STT session for the Azure AI Speech short-audio REST endpoint.
public final class AzureSpeechPortugalSTTSession: SpeechToTextSession, @unchecked Sendable {
    private struct State {
        var chunks: [AudioChunk] = []
        var byteCount = 0
        var finishing = false
        var upload: Task<HTTPResponse, Error>?
        var cancelled = false
        var utteranceID = UUID()
        var startedAt = Date()
    }

    private struct DetailedResponse: Decodable {
        struct NBestEntry: Decodable {
            let display: String?
            let confidence: Double?

            enum CodingKeys: String, CodingKey {
                case display = "Display"
                case confidence = "Confidence"
            }
        }

        let recognitionStatus: String
        let displayText: String?
        let nBest: [NBestEntry]?

        enum CodingKeys: String, CodingKey {
            case recognitionStatus = "RecognitionStatus"
            case displayText = "DisplayText"
            case nBest = "NBest"
        }
    }

    private let lock = NSLock()
    private var state = State()
    private let (stream, continuation) = AsyncThrowingStream<Transcript, Error>.makeStream(bufferingPolicy: .bufferingOldest(64))

    private let endpoint: URL
    private let providerID: String
    private let language: AzureNeuralLanguage
    private let expectedFormat: AudioFormat
    private let apiKey: Secret
    private let userAgent: String
    private let transport: any HTTPTransport

    public var transcripts: AsyncThrowingStream<Transcript, Error> { stream }

    init(
        endpoint: URL,
        providerID: String,
        language: AzureNeuralLanguage,
        expectedFormat: AudioFormat,
        apiKey: Secret,
        userAgent: String,
        transport: any HTTPTransport
    ) {
        self.endpoint = endpoint
        self.providerID = providerID
        self.language = language
        self.expectedFormat = expectedFormat
        self.apiKey = apiKey
        self.userAgent = userAgent
        self.transport = transport
    }

    private func withState<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    public func append(_ chunk: AudioChunk) async throws {
        guard chunk.format == expectedFormat else {
            throw VersaillesError.invalidInput(
                "Audio chunk format \(chunk.format) does not match session format \(expectedFormat)"
            )
        }
        try withState { state in
            guard !state.cancelled else {
                throw VersaillesError.invalidInput("Sessão de reconhecimento cancelada.")
            }
            guard !chunk.data.isEmpty else { return }
            let frameBytes = expectedFormat.channelCount * (expectedFormat.encoding == .pcmInt16 ? 2 : 4)
            let limit = min(16 * 1024 * 1024, 30 * Int(expectedFormat.sampleRate) * frameBytes)
            guard chunk.data.count.isMultiple(of: frameBytes),
                  chunk.data.count <= limit - state.byteCount,
                  state.chunks.count < 8192 else {
                state.chunks.removeAll()
                state.byteCount = 0
                state.cancelled = true
                state.upload?.cancel()
                throw VersaillesError.invalidInput("A gravação é inválida ou demasiado longa. O pedido foi descartado por inteiro.")
            }
            if state.chunks.isEmpty, SpeechPCMSilence.isSilent(chunk) { return }
            state.byteCount += chunk.data.count
            state.chunks.append(chunk)
        }
    }

    public func finishInput() async throws {
        let snapshot: (chunks: [AudioChunk], utteranceID: UUID, startedAt: Date) = try withState { state in
            guard !state.cancelled else {
                throw VersaillesError.invalidInput("Sessão de reconhecimento cancelada.")
            }
            guard !state.finishing else {
                throw VersaillesError.providerUnavailable("Já está a decorrer uma transcrição.")
            }
            state.finishing = true
            let snap = (chunks: state.chunks, utteranceID: state.utteranceID, startedAt: state.startedAt)
            state.chunks = []
            state.byteCount = 0
            state.utteranceID = UUID()
            state.startedAt = Date()
            return snap
        }
        defer { withState { $0.finishing = false; $0.upload = nil } }

        try Task.checkCancellation()
        guard !snapshot.chunks.isEmpty else { return }

        guard let wav = WAVEncoder.wav(from: snapshot.chunks) else {
            throw VersaillesError.invalidInput("Não há áudio válido para transcrever.")
        }

        let sampleRate = Int(expectedFormat.sampleRate)
        let headers: [String: String] = [
            "Ocp-Apim-Subscription-Key": apiKey.reveal(),
            "Content-Type": "audio/wav; codecs=audio/pcm; samplerate=\(sampleRate)",
            "Accept": "application/json",
            "User-Agent": userAgent,
        ]
        let request = HTTPRequest(
            url: endpoint,
            method: "POST",
            headers: headers,
            body: wav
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
            response = try await withTaskCancellationHandler(
                operation: { try await pending.value },
                onCancel: { pending.cancel() }
            )
            try Task.checkCancellation()
            guard !pending.isCancelled, !withState({ $0.cancelled }) else {
                throw VersaillesError.cancelled
            }
        } catch is CancellationError {
            throw VersaillesError.cancelled
        } catch let error as VersaillesError {
            if case let .http(status, _) = error {
                throw AzureSpeechPortugalSTTProvider.mapHTTPError(status: status)
            }
            throw error
        } catch {
            throw VersaillesError.network("Não foi possível contactar o serviço de reconhecimento da Azure.")
        }

        guard (200..<300).contains(response.statusCode) else {
            throw AzureSpeechPortugalSTTProvider.mapHTTPError(status: response.statusCode)
        }
        guard response.body.count <= 256 * 1024 else {
            throw VersaillesError.decoding("A resposta do serviço Azure AI Speech é demasiado longa.")
        }

        guard let parsed = try Self.parseRecognition(from: response.body) else {
            return
        }
        guard parsed.text.utf8.count <= 16_384 else {
            throw VersaillesError.invalidInput("A transcrição devolvida é demasiado longa.")
        }

        let transcript = Transcript(
            id: snapshot.utteranceID,
            text: parsed.text,
            isFinal: true,
            locale: language.rawValue,
            confidence: parsed.confidence,
            startedAt: snapshot.startedAt,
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

    /// Parses Azure REST STT JSON (`RecognitionStatus`, `DisplayText`, `NBest`).
    /// Returns `nil` for clean non-speech outcomes (`NoMatch`, `InitialSilenceTimeout`, `BabbleTimeout`).
    static func parseRecognition(from body: Data) throws -> (text: String, confidence: Double?)? {
        let decoded: DetailedResponse
        do {
            decoded = try JSONDecoder().decode(DetailedResponse.self, from: body)
        } catch {
            throw VersaillesError.decoding("Não foi possível interpretar a resposta JSON do Azure AI Speech.")
        }

        switch decoded.recognitionStatus {
        case "Success":
            let primary = decoded.displayText?.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = decoded.nBest?.first?.display?.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = (primary?.isEmpty == false) ? primary! : (fallback ?? "")
            guard !text.isEmpty else { return nil }
            let rawConfidence = decoded.nBest?.first?.confidence
            let confidence = rawConfidence.flatMap { $0.isFinite ? $0 : nil }
            return (text: text, confidence: confidence)
        case "NoMatch", "InitialSilenceTimeout", "BabbleTimeout", "EndOfDictation":
            return nil
        default:
            throw VersaillesError.providerUnavailable(
                "O serviço Azure AI Speech devolveu um estado de reconhecimento não bem-sucedido."
            )
        }
    }
}
