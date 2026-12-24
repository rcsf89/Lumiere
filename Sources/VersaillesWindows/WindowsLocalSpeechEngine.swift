import Foundation
import Dispatch
import CWinNative
import VersaillesCore
import VersaillesProviders

/// Only fixed identifiers are accepted; no executable, URL, path or automatic selection.
enum WindowsLocalSpeechEngine: String, CaseIterable {
    case whisper
    case parakeet = "parakeet-v3"
    case fluid = "fluid-speech-pro"
    static let key = "Lumiere.Windows.localSpeechEngine.v1"
    static var runtimeAvailable: Bool { lumiere_stt_static_available() == 1 }
    static var savedRaw: String { UserDefaults.standard.string(forKey: key) ?? Self.whisper.rawValue }
    static func canSelect(_ raw: String) -> Bool {
        guard let value = Self(rawValue: raw) else { return false }
        return value == .whisper || runtimeAvailable
    }
    static func decoder(whisper: (any OfflinePortugalDecoder)?, raw: String = savedRaw) -> (any OfflinePortugalDecoder)? {
        switch Self(rawValue: raw) {
        case .whisper: return whisper
        case .parakeet: return runtimeAvailable ? WindowsTransducerDecoder(model: 1) : nil
        case .fluid: return runtimeAvailable ? WindowsTransducerDecoder(model: 2) : nil
        case nil: return nil // Corrupt/future preference never changes the engine silently.
        }
    }
}

/// One user-initiated local speech session. The actor never reads files on construction.
/// The existing transport-free provider bounds audio, handles silence and rejects foreign locales.
private actor WindowsTransducerDecoder: OfflinePortugalDecoder {
    private final class Handle: @unchecked Sendable {
        let value: UnsafeMutableRawPointer
        init(_ value: UnsafeMutableRawPointer) { self.value = value }
        deinit { lumiere_stt_static_close(value) }
    }
    private let model: Int32
    private var handle: Handle?
    private var busy = false
    init(model: Int32) { self.model = model }

    func prepare() async throws {
        try Task.checkCancellation()
        guard !busy else { throw VersaillesError.providerUnavailable("O reconhecimento local está ocupado.") }
        if handle != nil { return }
        busy = true
        defer { busy = false }
        let id = model
        let loaded: Handle = try await Self.work {
            guard let raw = lumiere_stt_static_open(id) else {
                throw VersaillesError.providerUnavailable("Faltam ficheiros locais aprovados para este modelo.")
            }
            return Handle(raw)
        }
        try Task.checkCancellation()
        handle = loaded
    }

    func transcribe(pcm16: Data) async throws -> String {
        try Task.checkCancellation()
        guard let handle, !busy, !pcm16.isEmpty, pcm16.count <= 960_000, pcm16.count.isMultiple(of: 2) else {
            throw VersaillesError.invalidInput("O motor local não está disponível ou o áudio é inválido.")
        }
        busy = true
        defer { busy = false }
        let words: String = try await Self.work {
            let raw = pcm16.withUnsafeBytes { bytes in
                lumiere_stt_static_decode(handle.value, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
            guard let raw else { throw VersaillesError.providerUnavailable("O reconhecimento local não devolveu uma resposta.") }
            defer { versailles_win_free(raw) }
            guard let text = String(validatingCString: raw) else { throw VersaillesError.invalidInput("Transcrição inválida.") }
            return text
        }
        try Task.checkCancellation()
        return words
    }

    // Cancellation releases the caller immediately. Sherpa's synchronous API does not expose
    // mid-kernel abort. At most one bounded operation can finish privately afterwards, with
    // its retained handle; late output is discarded and cannot act or reach another provider.
    private static let lane = DispatchSemaphore(value: 1)
    private final class Job<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        private var continuation: CheckedContinuation<T, Error>?
        func start(_ c: CheckedContinuation<T, Error>) -> Bool {
            lock.lock()
            if stopped { lock.unlock(); c.resume(throwing: CancellationError()); return false }
            continuation = c; lock.unlock(); return true
        }
        func stop() {
            lock.lock(); stopped = true; let c = continuation; continuation = nil; lock.unlock()
            c?.resume(throwing: CancellationError())
        }
        var active: Bool { lock.lock(); defer { lock.unlock() }; return !stopped }
        func finish(_ result: Result<T, Error>) {
            lock.lock(); let c = continuation; continuation = nil; lock.unlock()
            c?.resume(with: result)
        }
    }
    private static func work<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        let job = Job<T>()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                guard job.start(continuation) else { return }
                guard Self.lane.wait(timeout: .now()) == .success else {
                    job.finish(.failure(VersaillesError.providerUnavailable("O motor local está ocupado.")))
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let result: Result<T, Error> = Result {
                        guard job.active else { throw CancellationError() }
                        return try operation()
                    }
                    Self.lane.signal()
                    job.finish(result)
                }
            }
        }, onCancel: { job.stop() })
    }
}
