import Foundation
import LumiereCore

/// Only suppress digital silence before the first sample; an energy threshold
/// here would discard quiet words and change the meaning of a command.
enum SpeechPCMSilence {
    static func isSilent(_ chunk: AudioChunk) -> Bool {
        switch chunk.format.encoding {
        case .pcmInt16:
            return !chunk.data.contains(where: { $0 != 0 })
        case .pcmFloat32:
            guard chunk.data.count.isMultiple(of: 4) else { return false }
            return chunk.data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
                for offset in stride(from: 0, to: bytes.count, by: 4) {
                    let bits = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                    if bits & 0x7fff_ffff != 0 { return false } // both +0 and -0 are silent
                }
                return true
            }
        }
    }
}

/// Integration point for a *reviewed, statically linked* on-device decoder.
/// No adapter from URL, executable, DLL path, or user-supplied configuration exists.
/// The engine must check its already-installed, explicitly approved model in prepare(),
/// respect Task cancellation during inference, and never persist or transmit the audio.
/// These are requirements for a future concrete backend, not a sandbox around one.
public protocol OfflinePortugalDecoder: Sendable {
    func prepare() async throws
    /// Input is 16 kHz, one channel, little-endian signed PCM16. An empty result means silence.
    func transcribe(pcm16: Data) async throws -> String
}

public enum LocalSpeechLocale: String, CaseIterable, Sendable {
    case portugal = "pt-PT", english = "en-US", spanish = "es-ES", french = "fr-FR"
    case german = "de-DE", japanese = "ja-JP", chinese = "zh-CN"

    public init?(tag: String) {
        let tag = tag.replacingOccurrences(of: "_", with: "-").lowercased()
        guard let value = Self.allCases.first(where: { $0.rawValue.lowercased() == tag }) else { return nil }
        self = value
    }
}

public protocol MultilingualLocalDecoder: OfflinePortugalDecoder {
    /// Prepare the exact requested language before any audio input is opened.
    /// Engines with language-specific models must override this requirement.
    func prepare(language: LocalSpeechLocale) async throws
    func transcribe(pcm16: Data, language: LocalSpeechLocale) async throws -> String
}

public extension MultilingualLocalDecoder {
    // A single multilingual model (e.g. the approved Whisper model) can
    // retain its existing preparation behavior. No locale is substituted.
    func prepare(language: LocalSpeechLocale) async throws { try await prepare() }
}

/// This recognizer cannot substitute a different language or fall back to a hosted provider.
public struct OfflinePortugalSpeechProvider: SpeechToTextProvider {
    public let id = ProviderID(rawValue: "lumiere-offline-pt-PT")
    public let kind: ProviderKind = .speechToText
    public let displayName = "Reconhecimento de fala local"
    public let capabilities: Set<Capability> = [.speechToText, .audioInput]
    public static let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
    /// 30 seconds; audio is held only in memory. Refuse an overlong request rather than act on a fragment.
    static let maxBytes = 30 * 16_000 * 2
    private let decoder: (any OfflinePortugalDecoder)?
    private let unavailableReason: VoiceInputFailureReason?

    public init(decoder: (any OfflinePortugalDecoder)? = nil, unavailableReason: VoiceInputFailureReason? = nil) {
        self.decoder = decoder
        self.unavailableReason = unavailableReason
    }

    public func supportedLocales() async -> [String] { decoder is any MultilingualLocalDecoder ? LocalSpeechLocale.allCases.map { $0.rawValue } : (decoder == nil ? [] : ["pt-PT"]) }

    public func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
        guard let language = LocalSpeechLocale(tag: locale) else {
            throw VoiceInputFailureReason.languageUnsupported.error
        }
        guard format == Self.format else {
            throw LumiereError.invalidInput("A voz local requer PCM16 mono a 16 kHz.")
        }
        guard let decoder else {
            throw (unavailableReason ?? .modelUnavailable).error
        }
        guard language == .portugal || decoder is any MultilingualLocalDecoder else {
            throw VoiceInputFailureReason.languageUnsupported.error
        }
        // VoicePipeline creates the session BEFORE opening the microphone.
        do {
            try Task.checkCancellation()
            try await SpeechDeadline.run(.seconds(20)) {
                if let multilingual = decoder as? any MultilingualLocalDecoder {
                    try await multilingual.prepare(language: language)
                } else {
                    try await decoder.prepare()
                }
            }
            try Task.checkCancellation()
        }
        catch is CancellationError { throw CancellationError() }
        catch {
            // Retain only closed app-owned reasons, never a decoder diagnostic.
            throw (VoiceInputFailureReason.recognize(error) ?? .modelPreparationFailed).error
        }
        return OfflinePortugalSession(decoder: decoder, providerID: id.rawValue, language: language)
    }
}

private actor OfflinePortugalSession: SpeechToTextSession {
    nonisolated let transcripts: AsyncThrowingStream<Transcript, Error>
    private let continuation: AsyncThrowingStream<Transcript, Error>.Continuation
    private let decoder: any OfflinePortugalDecoder
    private let providerID: String
    private var pcm = Data()
    private var began: Date?
    private var closed = false
    private var inFlight: Task<String, Error>?

    private let language: LocalSpeechLocale

    init(decoder: any OfflinePortugalDecoder, providerID: String, language: LocalSpeechLocale) {
        self.language = language
        self.decoder = decoder
        self.providerID = providerID
        let pair = AsyncThrowingStream<Transcript, Error>.makeStream(bufferingPolicy: .bufferingOldest(2))
        transcripts = pair.stream
        continuation = pair.continuation
    }

    private func close(_ failure: LumiereError? = nil) {
        closed = true
        inFlight?.cancel()
        inFlight = nil
        pcm = Data()
        began = nil
        if let failure { continuation.finish(throwing: failure) } else { continuation.finish() }
    }

    func append(_ chunk: AudioChunk) async throws {
        guard !closed else { throw LumiereError.cancelled }
        guard inFlight == nil else { throw LumiereError.invalidInput("A transcrição local ainda está em curso.") }
        guard chunk.format == OfflinePortugalSpeechProvider.format, chunk.data.count.isMultiple(of: 2),
              chunk.data.count <= OfflinePortugalSpeechProvider.maxBytes - pcm.count else {
            let error = LumiereError.invalidInput("Áudio inválido ou superior a 30 segundos. O pedido foi descartado por inteiro.")
            close(error)
            throw error
        }
        guard !chunk.data.isEmpty else { return }
        if pcm.isEmpty, SpeechPCMSilence.isSilent(chunk) { return }
        if began == nil { began = Date() }
        pcm.append(chunk.data)
    }

    func finishInput() async throws {
        guard !closed else { throw LumiereError.cancelled }
        guard inFlight == nil else { throw LumiereError.invalidInput("A transcrição local ainda está em curso.") }
        guard !pcm.isEmpty, let startedAt = began else { return }
        let audio = pcm, engine = decoder, language = self.language
        pcm = Data()
        began = nil
        let task = Task {
            try Task.checkCancellation()
            return try await SpeechDeadline.run(.seconds(40)) {
                if let multilingual = engine as? any MultilingualLocalDecoder {
                    return try await multilingual.transcribe(pcm16: audio, language: language)
                }
                return try await engine.transcribe(pcm16: audio)
            }
        }
        inFlight = task
        defer { inFlight = nil }
        let text: String
        do {
            text = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            try Task.checkCancellation()
        } catch {
            if closed || Task.isCancelled || task.isCancelled || error is CancellationError {
                close()
                throw LumiereError.cancelled
            }
            // Third-party decoder errors may contain a model path or transcript; do not propagate them.
            let deadline = (error as? LumiereError) == .timeout ||
                (error as? LumiereError) == .providerUnavailable("voice-timeout")
            let failure = (VoiceInputFailureReason.recognize(error) ??
                (deadline ? .recognitionTimeout : .recognitionFailed)).error
            close(failure)
            throw failure
        }
        // A non-cooperative decoder can still return after cancel(): never publish its stale words.
        guard !closed, !task.isCancelled else { throw LumiereError.cancelled }
        guard text.utf8.count <= 16_384 else {
            let failure = LumiereError.invalidInput("O motor local devolveu uma transcrição demasiado longa.")
            close(failure); throw failure
        }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        let final = Transcript(id: UUID(), text: words, isFinal: true, locale: language.rawValue,
                               startedAt: startedAt, updatedAt: Date(), providerID: providerID)
        switch continuation.yield(final) {
        case .enqueued: return
        case .terminated: close(); throw LumiereError.cancelled
        case .dropped: break
        @unknown default: break
        }
        let failure = LumiereError.invalidInput("Não foi possível entregar a transcrição em segurança.")
        close(failure); throw failure
    }

    func cancel() async { close() }
}
