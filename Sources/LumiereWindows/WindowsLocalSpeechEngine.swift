import Foundation
import Dispatch
import CWinNative
import LumiereCore
import LumiereRuntime
import LumiereProviders

/// Only fixed identifiers are accepted; no executable, URL, path or automatic selection.
enum WindowsLocalSpeechEngine: String, CaseIterable {
    case whisper
    case parakeet = "parakeet-v3"
    case fluid = "fluid-speech-pro"
    case regionalDual = "regional-dual"
    static let key = "Lumiere.Windows.localSpeechEngine.v1"
    static var runtimeAvailable: Bool { lumiere_stt_static_available() == 1 }
    /// Only the approved native distribution can make this true. Metadata
    /// eligibility is not proof of weight loading or an inference result.
    static var dualRuntimeAvailable: Bool { lumiere_stt_dual_available() == 1 }

    static func initialEngine(dualAvailable: Bool, hasLegacyWhisperChoice: Bool) -> Self {
        dualAvailable && !hasLegacyWhisperChoice ? .regionalDual : .whisper
    }
    static func storedEngine(defaults: UserDefaults = .standard) -> String {
        guard let value = defaults.object(forKey: key) else {
            // Previous builds could persist an explicit Whisper model choice
            // without the engine key. Preserve it, including invalid values.
            let legacy = defaults.object(forKey: WindowsWhisperLocalPreference.modelProfileKey) != nil ||
                defaults.object(forKey: WindowsWhisperLocalPreference.modelDirectoryKey) != nil
            return initialEngine(dualAvailable: !legacy && dualRuntimeAvailable,
                                 hasLegacyWhisperChoice: legacy).rawValue
        }
        // Do not leak or use an arbitrary stored path/URL, or coerce an invalid value.
        return (value as? String).flatMap(Self.init(rawValue:))?.rawValue ?? "unavailable"
    }
    static var savedRaw: String { storedEngine() }
    /// Called only after saving an explicit Settings engine selection. This resets
    /// references to the selected bundled model, never a file on disk.
    static func persistExplicitSelection(_ raw: String, defaults: UserDefaults) {
        guard let engine = Self(rawValue: raw) else { return }
        if engine == .whisper {
            WindowsWhisperLocalPreference.setModelProfile(.base, defaults: defaults)
            WindowsWhisperLocalPreference.setModelDirectory("", defaults: defaults)
        }
        defaults.set(raw, forKey: key)
    }
    static func displayedEngine(defaults: UserDefaults = .standard) -> String {
        let raw = storedEngine(defaults: defaults)
        return raw == Self.whisper.rawValue && !WindowsWhisperLocalPreference.permitsBundledBase(defaults: defaults)
            ? "unavailable" : raw
    }

    /// Pure per-engine availability for Settings labels. Eligibility is not
    /// readiness: model files are still verified only when dictation starts.
    /// Only a new installation of an eligible dual edition can default to
    /// dual. A present unknown value selects nothing and never falls back.
    struct Resolution: Equatable {
        let whisperAvailable: Bool
        let parakeetAvailable: Bool
        let fluidAvailable: Bool
        let regionalDualAvailable: Bool
        let selected: WindowsLocalSpeechEngine?
        func isAvailable(_ engine: WindowsLocalSpeechEngine) -> Bool {
            switch engine {
            case .whisper: return whisperAvailable
            case .parakeet: return parakeetAvailable
            case .fluid: return fluidAvailable
            case .regionalDual: return regionalDualAvailable
            }
        }
        var selectedAvailable: Bool { selected.map(isAvailable) ?? false }
    }
    static func resolve(savedRaw: String?, whisperEligible: Bool,
                        transducerRuntime: Bool, dualAvailable: Bool = false,
                        hasLegacyWhisperChoice: Bool = false) -> Resolution {
        Resolution(whisperAvailable: whisperEligible,
                   parakeetAvailable: transducerRuntime,
                   fluidAvailable: transducerRuntime,
                   regionalDualAvailable: dualAvailable,
                   selected: savedRaw.map { Self(rawValue: $0) } ??
                       initialEngine(dualAvailable: dualAvailable, hasLegacyWhisperChoice: hasLegacyWhisperChoice))
    }
    static func canSelect(_ raw: String) -> Bool {
        switch Self(rawValue: raw) {
        case .whisper: return true
        case .parakeet, .fluid: return runtimeAvailable
        case .regionalDual: return dualRuntimeAvailable
        case nil: return false
        }
    }
    /// Explains an already unavailable decoder; it does not provision a model,
    /// choose a fallback or alter the saved selection.
    static func unavailableReason(raw: String, baseSelected: Bool, whisperCompiled: Bool,
                                  transducerCompiled: Bool, dualAvailable: Bool = false) -> VoiceInputFailureReason {
        switch Self(rawValue: raw) {
        case nil: return .selectionInvalid
        case .whisper:
            guard baseSelected else { return .selectionInvalid }
            return whisperCompiled ? .modelUnavailable : .engineMissing
        case .parakeet, .fluid:
            return transducerCompiled ? .modelUnavailable : .engineMissing
        case .regionalDual:
            // Dual eligibility covers both the approved native runtime and
            // package metadata; a false result cannot distinguish their causes.
            return dualAvailable ? .modelPreparationFailed : .modelUnavailable
        }
    }

    static func provider(whisper: (any OfflinePortugalDecoder)?, raw: String = savedRaw,
                         defaults: UserDefaults = .standard) -> OfflinePortugalSpeechProvider {
        let selected = decoder(whisper: whisper, raw: raw, defaults: defaults)
        let reason: VoiceInputFailureReason? = selected == nil ? unavailableReason(
            raw: raw, baseSelected: WindowsWhisperLocalPreference.permitsBundledBase(defaults: defaults),
            whisperCompiled: WindowsWhisperPortugalDecoder.engineIsCompiled,
            transducerCompiled: runtimeAvailable, dualAvailable: dualRuntimeAvailable) : nil
        return OfflinePortugalSpeechProvider(decoder: selected, unavailableReason: reason)
    }

    static func decoder(whisper: (any OfflinePortugalDecoder)?, raw: String = savedRaw, defaults: UserDefaults = .standard) -> (any OfflinePortugalDecoder)? {
        switch Self(rawValue: raw) {
        case .whisper: return WindowsWhisperLocalPreference.permitsBundledBase(defaults: defaults) ? whisper : nil
        case .parakeet: return runtimeAvailable ? WindowsTransducerDecoder(model: 1) : nil
        case .fluid: return runtimeAvailable ? WindowsTransducerDecoder(model: 2) : nil
        case .regionalDual: return dualRuntimeAvailable ? WindowsRegionalDualDecoder() : nil
        case nil: return nil // Corrupt/future preference never changes the engine silently.
        }
    }
}

/// Diagnostic for the current CLI process/package. No filesystem discovery, audio or inference.
public enum WindowsLocalSpeechPreflight {
    public struct Report: Encodable, Sendable {
        let schema = 1
        let scope = "current-executable"
        let locale: String
        let engine: String
        let status: String
        let weightsVerified = false
        let inferenceTested = false
    }
    public static func status() -> Report {
        let raw = WindowsLocalSpeechEngine.savedRaw
        let result = classify(raw: raw, baseSelected: WindowsWhisperLocalPreference.permitsBundledBase(),
                              whisperCompiled: WindowsWhisperPortugalDecoder.engineIsCompiled,
                              manifestAndSizeEligible: WindowsWhisperActivation.bundledMetadataEligible(),
                              transducerCompiled: WindowsLocalSpeechEngine.runtimeAvailable,
                              dualAvailable: WindowsLocalSpeechEngine.dualRuntimeAvailable)
        let locale = SpeechLanguage.current().localRecognitionLocale()
        let supported: Bool = switch WindowsLocalSpeechEngine(rawValue: raw) {
        case .whisper, .regionalDual: LocalSpeechLocale(tag: locale) != nil
        case .parakeet, .fluid: locale == "pt-PT"
        case nil: false
        }
        let eligible = result == "eligible-pending-weight-verification" || result == "runtime-present-model-not-checked"
        return Report(locale: locale, engine: raw, status: eligible && !supported ? "unsupported-locale" : result)
    }
    /// Lazy checks: no manifest read for an invalid selection, dormant build or unrelated engine.
    static func classify(raw: String, baseSelected: @autoclosure () -> Bool, whisperCompiled: @autoclosure () -> Bool,
                         manifestAndSizeEligible: @autoclosure () -> Bool, transducerCompiled: @autoclosure () -> Bool,
                         dualAvailable: @autoclosure () -> Bool = false) -> String {
        switch WindowsLocalSpeechEngine(rawValue: raw) {
        case nil: return "unknown-engine"
        case .whisper:
            guard baseSelected() else { return "unsupported-model-selection" }
            guard whisperCompiled() else { return "static-runtime-missing" }
            return manifestAndSizeEligible() ? "eligible-pending-weight-verification" : "missing-or-unapproved-resources"
        case .parakeet, .fluid:
            return transducerCompiled() ? "runtime-present-model-not-checked" : "static-runtime-missing"
        case .regionalDual:
            return dualAvailable() ? "eligible-pending-weight-verification" : "missing-or-unapproved-resources"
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
        guard !busy else { throw VoiceInputFailureReason.engineBusy.error }
        if handle != nil { return }
        busy = true
        defer { busy = false }
        let id = model
        let loaded: Handle = try await Self.work {
            guard let raw = lumiere_stt_static_open(id) else {
                throw VoiceInputFailureReason.modelUnavailable.error
            }
            return Handle(raw)
        }
        try Task.checkCancellation()
        handle = loaded
    }

    func transcribe(pcm16: Data) async throws -> String {
        try Task.checkCancellation()
        guard let handle, !busy, !pcm16.isEmpty, pcm16.count <= 960_000, pcm16.count.isMultiple(of: 2) else {
            throw LumiereError.invalidInput("O motor local não está disponível ou o áudio é inválido.")
        }
        busy = true
        defer { busy = false }
        let words: String = try await Self.work {
            let raw = pcm16.withUnsafeBytes { bytes in
                lumiere_stt_static_decode(handle.value, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
            guard let raw else { throw LumiereError.providerUnavailable("O reconhecimento local não devolveu uma resposta.") }
            defer { lumiere_win_free(raw) }
            guard let text = String(validatingCString: raw) else { throw LumiereError.invalidInput("Transcrição inválida.") }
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
    fileprivate static func work<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        let job = Job<T>()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                guard job.start(continuation) else { return }
                guard Self.lane.wait(timeout: .now()) == .success else {
                    job.finish(.failure(VoiceInputFailureReason.engineBusy.error))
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

/// A prepared, language-specific local session. The fake seam in tests has
/// exactly the same lifetime and never requires a native runtime or audio.
protocol WindowsRegionalDualSession: Sendable {
    func transcribe(pcm16: Data) throws -> String
}

private final class WindowsNativeRegionalDualSession: WindowsRegionalDualSession, @unchecked Sendable {
    private let value: UnsafeMutableRawPointer

    init(locale: LocalSpeechLocale) throws {
        // Canonical BCP-47 only. The native bridge pins Parakeet V3 for the
        // five European locales and Cohere Transcribe 2 Nano for ja/zh.
        // Its open path validates the approved runtime and selected model.
        guard let value = locale.rawValue.withCString({ lumiere_stt_dual_open($0) }) else {
            throw VoiceInputFailureReason.modelUnavailable.error
        }
        self.value = value
    }

    deinit { lumiere_stt_dual_close(value) }

    func transcribe(pcm16: Data) throws -> String {
        let raw = pcm16.withUnsafeBytes { bytes in
            lumiere_stt_dual_decode(value, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }
        guard let raw else { throw VoiceInputFailureReason.recognitionFailed.error }
        defer { lumiere_win_free(raw) }
        guard let text = String(validatingCString: raw),
              text.utf8.count <= 16_384, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceInputFailureReason.recognitionFailed.error
        }
        return text
    }
}

/// A selected regional dual engine never tries another locale or engine.
/// The provider prepares a locale before audio capture; a session cannot
/// transcribe using a different model, even after a failed preparation.
actor WindowsRegionalDualDecoder: MultilingualLocalDecoder {
    typealias OpenSession = @Sendable (LocalSpeechLocale) throws -> any WindowsRegionalDualSession
    private let openSession: OpenSession
    private var prepared: (locale: LocalSpeechLocale, session: any WindowsRegionalDualSession)?
    private var busy = false

    init() {
        openSession = { try WindowsNativeRegionalDualSession(locale: $0) }
    }

    init(openSession: @escaping OpenSession) {
        self.openSession = openSession
    }

    // Legacy language-free calls must not silently choose a model.
    func prepare() async throws { throw VoiceInputFailureReason.languageUnsupported.error }
    func transcribe(pcm16: Data) async throws -> String { throw VoiceInputFailureReason.languageUnsupported.error }

    func prepare(language: LocalSpeechLocale) async throws {
        try Task.checkCancellation()
        guard !busy else { throw VoiceInputFailureReason.engineBusy.error }
        busy = true
        defer { busy = false }
        if prepared?.locale == language {
            // A cancelled synchronous decode may still own the shared lane.
            // Do not open a new microphone against an engine that is still busy.
            try await WindowsTransducerDecoder.work {}
            try Task.checkCancellation()
            return
        }
        // A failed attempt at a different locale must not leave the old
        // model eligible for a subsequent decode.
        prepared = nil
        let opener = openSession
        let loaded: any WindowsRegionalDualSession = try await WindowsTransducerDecoder.work {
            try opener(language)
        }
        try Task.checkCancellation()
        prepared = (language, loaded)
    }

    func transcribe(pcm16: Data, language: LocalSpeechLocale) async throws -> String {
        try Task.checkCancellation()
        guard !busy else { throw VoiceInputFailureReason.engineBusy.error }
        guard let prepared, prepared.locale == language else {
            throw VoiceInputFailureReason.modelPreparationFailed.error
        }
        guard !pcm16.isEmpty, pcm16.count <= 960_000, pcm16.count.isMultiple(of: 2) else {
            throw LumiereError.invalidInput("O áudio não tem o formato ou a duração admitidos.")
        }
        busy = true
        defer { busy = false }
        // Retain this exact handle throughout the synchronous native call.
        // Cancellation releases the caller; any late native result is discarded
        // and the handle remains alive until the call has physically returned.
        let session = prepared.session
        let words: String = try await WindowsTransducerDecoder.work {
            try session.transcribe(pcm16: pcm16)
        }
        try Task.checkCancellation()
        return words
    }
}
