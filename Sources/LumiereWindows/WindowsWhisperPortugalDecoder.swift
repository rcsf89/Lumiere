import Foundation
import Dispatch
import CWinNative
import LumiereCore
import LumiereProviders

/// Native backend for an explicitly approved static Whisper build.
/// The ordinary product does not supply a decoder, engine or model. The only
/// construction path accepts bytes supplied by a trusted composition root;
/// configuration strings, file paths, URLs and subprocesses are not accepted.
public actor WindowsWhisperPortugalDecoder: MultilingualLocalDecoder {
    public static let maxModelBytes = 512 * 1024 * 1024
    /// Reports compile-time presence only, never model readiness.
    public static var engineIsCompiled: Bool { lumiere_win_whisper_compiled() == 1 }

    private final class Model: @unchecked Sendable {
        let handle: UnsafeMutableRawPointer
        init(_ handle: UnsafeMutableRawPointer) { self.handle = handle }
        deinit { lumiere_win_whisper_close(handle) }
    }
    private final class Cancellation: @unchecked Sendable {
        let handle: UnsafeMutableRawPointer
        init?() {
            guard let handle = lumiere_win_whisper_cancel_token() else { return nil }
            self.handle = handle
        }
        // The native token contains only an atomic flag. The task retains this
        // wrapper until the synchronous native call returns.
        func cancel() { lumiere_win_whisper_cancel(handle) }
        deinit { lumiere_win_whisper_cancel_token_free(handle) }
    }

    private let queue = DispatchQueue(label: "lumiere.whisper.cpu", qos: .userInitiated)
    private let approvalManifestBytes: Data
    private let approvedManifest: WindowsWhisperApprovalManifest
    private var pendingModel: Data?
    private var model: Model?
    private var busy = false

    public init(approvalManifestBytes: Data, approvedModelBytes: Data) throws {
        let manifest = try WindowsWhisperApprovalManifest.verifyForThisBuild(approvalManifestBytes)
        guard approvedModelBytes.count == manifest.model.bytes,
              !approvedModelBytes.isEmpty, approvedModelBytes.count <= Self.maxModelBytes else {
            throw LumiereError.invalidInput("O tamanho do modelo de voz local é inválido.")
        }
        // The native initializer checks the same approval again and verifies
        // the actual weights against their compiled size and digest.
        self.approvedManifest = manifest
        self.approvalManifestBytes = approvalManifestBytes
        pendingModel = approvedModelBytes
    }

    public func prepare() async throws {
        try Task.checkCancellation()
        guard !busy else { throw VoiceInputFailureReason.engineBusy.error }
        if model != nil { return }
        guard let bytes = pendingModel else {
            throw VoiceInputFailureReason.modelUnavailable.error
        }
        busy = true
        defer { busy = false }
        let approval = approvalManifestBytes, sha = approvedManifest.model.sha256
        let loaded: Model = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var opaque: UnsafeMutableRawPointer?
                let result = bytes.withUnsafeBytes { raw in
                    approval.withUnsafeBytes { manifest in
                        sha.withCString { digest in
                            lumiere_win_whisper_open(manifest.bindMemory(to: UInt8.self).baseAddress,
                                manifest.count, digest, raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &opaque)
                        }
                    }
                }
                guard result == 0, let opaque else {
                    if let opaque { lumiere_win_whisper_close(opaque) }
                    continuation.resume(throwing: Self.failure(result))
                    return
                }
                continuation.resume(returning: Model(opaque))
            }
        }
        // Model loading itself is synchronous and may not be interruptible.
        // On cancellation, discard the context rather than opening a microphone.
        try Task.checkCancellation()
        model = loaded
        pendingModel = nil
    }

    public func transcribe(pcm16: Data) async throws -> String {
        try await transcribe(pcm16: pcm16, language: .portugal)
    }

    public func transcribe(pcm16: Data, language: LocalSpeechLocale) async throws -> String {
        let code: Int32 = switch language {
        case .portugal: 0
        case .english: 1
        case .spanish: 2
        case .french: 3
        case .german: 4
        case .japanese: 5
        case .chinese: 6
        }
        try Task.checkCancellation()
        guard !busy else { throw VoiceInputFailureReason.engineBusy.error }
        guard let model else { throw VoiceInputFailureReason.modelPreparationFailed.error }
        guard !pcm16.isEmpty, pcm16.count <= 30 * 16_000 * 2, pcm16.count.isMultiple(of: 2) else {
            throw LumiereError.invalidInput("O áudio não tem o formato ou a duração admitidos.")
        }
        guard let cancellation = Cancellation() else {
            throw LumiereError.providerUnavailable("Não foi possível preparar o cancelamento do motor de voz local.")
        }
        busy = true
        defer { busy = false }
        let text: String = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    var output: UnsafeMutablePointer<CChar>?
                    let result = pcm16.withUnsafeBytes { raw in
                        lumiere_win_whisper_decode(model.handle, raw.bindMemory(to: UInt8.self).baseAddress,
                                                  raw.count, code, cancellation.handle, &output)
                    }
                    defer { if let output { lumiere_win_free(output) } }
                    guard result == 0, let output, let text = String(validatingCString: output) else {
                        continuation.resume(throwing: Self.failure(result))
                        return
                    }
                    continuation.resume(returning: text)
                }
            }
        }, onCancel: { cancellation.cancel() })
        try Task.checkCancellation()
        return text
    }

    private static func failure(_ result: Int32) -> LumiereError {
        switch result {
        case 1: VoiceInputFailureReason.engineMissing.error
        case 2: .invalidInput("O áudio ou modelo de voz não é válido.")
        case 3: VoiceInputFailureReason.modelUnavailable.error
        case 4: .cancelled
        case 6: .invalidInput("Não consegui reconhecer a frase com confiança. Repete ou escreve o pedido.")
        case 7: .timeout
        default: .providerUnavailable("O motor de voz local não conseguiu processar o pedido.")
        }
    }
}
