import Foundation
import LumiereCore
import LumiereRuntime

/// Bounded PCM pre-roll ring buffer scoped to a monotonic session generation.
///
/// Never retains audio while disarmed, automatically evicts the oldest PCM chunks when
/// capacity is exceeded (wrap-around), rejects stale-generation appends, and wipes
/// buffered audio immediately on stop or permission revoke.
public final class WindowsPreListenRingBuffer: @unchecked Sendable {
    public let maxBytes: Int
    public let maxChunks: Int

    private let lock = NSLock()
    private var isArmedState: Bool = false
    private var currentGeneration: UInt64 = 0
    private var activeFormat: AudioFormat?
    private var ring: [AudioChunk] = []
    private var totalBytes: Int = 0

    /// Creates a bounded pre-listen ring buffer.
    /// - Parameters:
    ///   - maxBytes: Maximum PCM payload bytes retained (clamped to `1_024...(2 * 1024 * 1024)`).
    ///     Default `64_000` bytes (~2 seconds at 16 kHz mono PCM16).
    ///   - maxChunks: Maximum number of chunks retained (clamped to `4...512`).
    public init(maxBytes: Int = 64_000, maxChunks: Int = 128) {
        self.maxBytes = min(2 * 1024 * 1024, max(1_024, maxBytes))
        self.maxChunks = min(512, max(4, maxChunks))
    }

    public var isArmed: Bool {
        lock.withLock { isArmedState }
    }

    public var generation: UInt64 {
        lock.withLock { currentGeneration }
    }

    public var bufferedByteCount: Int {
        lock.withLock { totalBytes }
    }

    public var bufferedChunkCount: Int {
        lock.withLock { ring.count }
    }

    /// Starts a new armed pre-listen session, wiping any previous audio and advancing the generation.
    @discardableResult
    public func beginSession() -> UInt64 {
        lock.withLock {
            wipeLocked()
            currentGeneration &+= 1
            if currentGeneration == 0 { currentGeneration = 1 }
            isArmedState = true
            return currentGeneration
        }
    }

    /// Appends a PCM chunk to the ring buffer if armed and `generation` matches the active session.
    ///
    /// If a single chunk exceeds `maxBytes`, only its trailing sample-aligned bytes up to `maxBytes`
    /// are kept so the ring never exceeds its memory ceiling.
    @discardableResult
    public func append(_ chunk: AudioChunk, generation: UInt64) -> Bool {
        guard !chunk.data.isEmpty, chunk.format.sampleRate.isFinite,
              (8000...192000).contains(chunk.format.sampleRate),
              (1...8).contains(chunk.format.channelCount) else { return false }
        let stride = chunk.format.channelCount * (chunk.format.encoding == .pcmInt16 ? 2 : 4)
        guard chunk.data.count.isMultiple(of: stride) else { return false }
        return lock.withLock {
            guard isArmedState, generation == currentGeneration else { return false }
            if let activeFormat, activeFormat != chunk.format {
                wipeLocked()
            }
            activeFormat = chunk.format

            let storedChunk: AudioChunk
            if chunk.data.count > maxBytes {
                let frameStride = max(1, chunk.format.channelCount * (chunk.format.encoding == .pcmInt16 ? 2 : 4))
                let keepBytes = (maxBytes / frameStride) * frameStride
                guard keepBytes > 0 else { return false }
                let tail = chunk.data.suffix(keepBytes)
                storedChunk = AudioChunk(format: chunk.format, data: Data(tail), hostTimeNanos: chunk.hostTimeNanos)
            } else {
                storedChunk = chunk
            }

            ring.append(storedChunk)
            totalBytes += storedChunk.data.count

            while (totalBytes > maxBytes || ring.count > maxChunks) && !ring.isEmpty {
                let dropped = ring.removeFirst()
                totalBytes -= dropped.data.count
            }
            if totalBytes < 0 { totalBytes = 0 }
            return true
        }
    }

    /// Returns a chronological snapshot of buffered pre-roll chunks without clearing them.
    public func snapshot(generation: UInt64) -> [AudioChunk] {
        lock.withLock {
            guard isArmedState, generation == currentGeneration else { return [] }
            return ring
        }
    }

    /// Returns buffered pre-roll chunks in chronological order and wipes the buffer while staying armed.
    public func drain(generation: UInt64) -> [AudioChunk] {
        lock.withLock {
            guard isArmedState, generation == currentGeneration else { return [] }
            let drained = ring
            wipeLocked()
            return drained
        }
    }

    /// Immediately disarms the buffer, wipes all stored PCM bytes, and invalidates the active generation.
    public func stopAndWipe() {
        lock.withLock {
            wipeLocked()
            isArmedState = false
            currentGeneration &+= 1
        }
    }

    /// Immediately wipes all stored PCM bytes and disarms on permission revocation or privacy stop.
    public func revokeAndWipe() {
        stopAndWipe()
    }

    private func wipeLocked() {
        ring.removeAll(keepingCapacity: false)
        totalBytes = 0
        activeFormat = nil
    }
}

/// Optional opt-in wake word configuration for Windows (strictly European Portuguese, PT-PT).
///
/// Off by default (`isEnabled == false`). The microphone must never be opened for wake listening
/// unless the user explicitly enables it, grants microphone permission, and arms the controller.
public struct WindowsWakeConfiguration: Equatable, Sendable {
    public static let enabledKey = "Lumiere.windows.wake.enabled"
    public static let phrasesKey = "Lumiere.windows.wake.phrases"
    public static let sensitivityKey = "Lumiere.windows.wake.sensitivity"
    public static let preListenMaxBytesKey = "Lumiere.windows.wake.preListenMaxBytes"

    public static let defaultLocale = "pt-PT"
    public static let defaultPhrases: [String] = ["Lumière", "Olá Lumière"]
    public static let defaultPreListenMaxBytes = 64_000

    /// Strictly PT-PT lead-in lexicon (no PT-BR fillers such as "oi", "tá", "aí", "alô").
    public static let portugalLexicon = WakeLexicon(
        leadIns: ["olá", "ora", "então", "bom", "ah", "eh", "hum", "hm", "ok", "okay"],
        maximumLeadIns: 2,
        greetings: ["olá", "ok", "okay"]
    )

    /// Default configuration: wake word disabled.
    public static let disabled = WindowsWakeConfiguration(isEnabled: false)

    public let isEnabled: Bool
    public let locale: String
    public let phrases: [String]
    public let sensitivity: WakeSensitivity
    public let preListenMaxBytes: Int

    public init(
        isEnabled: Bool = false,
        locale: String = WindowsWakeConfiguration.defaultLocale,
        phrases: [String] = WindowsWakeConfiguration.defaultPhrases,
        sensitivity: WakeSensitivity = .strict,
        preListenMaxBytes: Int = WindowsWakeConfiguration.defaultPreListenMaxBytes
    ) {
        self.isEnabled = isEnabled
        self.locale = locale
        self.phrases = WakeSettings.sanitized(phrases)
        self.sensitivity = sensitivity
        self.preListenMaxBytes = min(2 * 1024 * 1024, max(1_024, preListenMaxBytes))
    }

    /// True only when the configured locale is strictly European Portuguese (`pt-PT`).
    public var isPortugalLocale: Bool {
        WindowsSapiPortugalPreference.isPortugal(locale)
    }

    /// True only when explicitly opted in, strictly PT-PT, and at least one valid wake phrase exists.
    public var isEligibleToArm: Bool {
        isEnabled && isPortugalLocale && !phrases.isEmpty
    }

    public static func load(from defaults: UserDefaults = .standard) -> WindowsWakeConfiguration {
        let enabled = defaults.object(forKey: enabledKey) as? Bool ?? false
        let phrases = defaults.object(forKey: phrasesKey) as? [String] ?? defaultPhrases
        let sensitivity = defaults.string(forKey: sensitivityKey).flatMap(WakeSensitivity.init(rawValue:)) ?? .strict
        let maxBytes = defaults.object(forKey: preListenMaxBytesKey) as? Int ?? defaultPreListenMaxBytes
        return WindowsWakeConfiguration(
            isEnabled: enabled,
            locale: defaultLocale,
            phrases: phrases,
            sensitivity: sensitivity,
            preListenMaxBytes: maxBytes
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: Self.enabledKey)
        defaults.set(phrases, forKey: Self.phrasesKey)
        defaults.set(sensitivity.rawValue, forKey: Self.sensitivityKey)
        defaults.set(preListenMaxBytes, forKey: Self.preListenMaxBytesKey)
    }
}

/// Result of evaluating a transcript against the Windows PT-PT wake word detector.
public enum WindowsWakeMatchResult: Equatable, Sendable {
    /// Wake listening is disabled by configuration (default).
    case disabled
    /// Controller is not armed (microphone closed).
    case notArmed
    /// Configured locale is not European Portuguese (`pt-PT`).
    case rejectedLocale(String)
    /// Transcript does not open with a configured PT-PT wake phrase.
    case noMatch
    /// Partial transcript could still complete into a wake phrase.
    case pending
    /// Transcript matched a configured PT-PT wake phrase, with optional trailing request.
    case matched(phrase: String, request: String?)
}

/// Coordinates the Windows pre-listening ring buffer and optional PT-PT wake word detection.
///
/// Guarantees:
/// - Off by default; never opens or authorizes the microphone unless explicitly enabled,
///   permitted, configured for PT-PT, and armed.
/// - Disarming or revoking permission wipes buffered pre-roll audio immediately.
/// - All transcripts evaluated while disabled or disarmed are rejected without matching.
public final class WindowsWakeAndPreListenController: @unchecked Sendable {
    private let lock = NSLock()
    private var currentConfig: WindowsWakeConfiguration
    private var detector: WakePhraseDetector
    private var isArmedState: Bool = false
    /// The suspension latch: set by ``suspendAndDisarm()``, cleared only by
    /// ``allowExplicitArm()``. While it is set, arming is refused however it
    /// is asked for, so unlocking, a configuration reload or a permission
    /// coming back never re-arms wake listening by themselves.
    private var isSuspendedState: Bool = false
    private var activeGeneration: UInt64 = 0
    private var preListenBuffer: WindowsPreListenRingBuffer
    private var bufferGeneration: UInt64 = 0
    public var bufferedByteCount: Int { lock.withLock { preListenBuffer.bufferedByteCount } }

    // Keep activeGeneration independent of the ring: replacing the ring resets its
    // own counter, but must never revalidate callbacks from an earlier capture.
    private func disarmLocked() {
        isArmedState = false
        bufferGeneration = 0
        preListenBuffer.stopAndWipe()
    }

    public init(configuration: WindowsWakeConfiguration = .disabled) {
        self.currentConfig = configuration
        self.preListenBuffer = WindowsPreListenRingBuffer(maxBytes: configuration.preListenMaxBytes)
        self.detector = WakePhraseDetector(
            phrases: configuration.phrases,
            sensitivity: configuration.sensitivity,
            lexicon: WindowsWakeConfiguration.portugalLexicon
        )
    }

    public var configuration: WindowsWakeConfiguration {
        lock.withLock { currentConfig }
    }

    public var isArmed: Bool {
        lock.withLock { isArmedState }
    }

    /// Whether the suspension latch is set: disarmed, wiped, and refusing
    /// to arm until ``allowExplicitArm()``.
    public var isSuspended: Bool {
        lock.withLock { isSuspendedState }
    }

    /// True only when opt-in wake is enabled, locale is PT-PT, phrases exist, and the controller is armed.
    public var canOpenMicrophone: Bool {
        lock.withLock { isArmedState && !isSuspendedState && currentConfig.isEligibleToArm }
    }

    /// Updates wake configuration. Disabling wake or switching away from PT-PT immediately disarms and wipes audio.
    /// It never clears the suspension latch: a reload after unlocking does not re-arm wake listening.
    public func updateConfiguration(_ newConfiguration: WindowsWakeConfiguration) {
        lock.withLock {
            guard newConfiguration != currentConfig else { return }
            disarmLocked()
            preListenBuffer = WindowsPreListenRingBuffer(maxBytes: newConfiguration.preListenMaxBytes)
            currentConfig = newConfiguration
            detector = WakePhraseDetector(
                phrases: newConfiguration.phrases,
                sensitivity: newConfiguration.sensitivity,
                lexicon: WindowsWakeConfiguration.portugalLexicon
            )
        }
    }

    /// Explicitly arms pre-listening and wake detection.
    ///
    /// Never opens the microphone unless `configuration.isEnabled` is true, `locale` is PT-PT,
    /// at least one valid phrase is configured, and `hasMicrophonePermission` is true.
    public func arm(hasMicrophonePermission: Bool) -> Result<UInt64, LumiereError> {
        lock.withLock {
            guard !isSuspendedState else {
                disarmLocked()
                return .failure(.unsupported("A palavra de ativação está suspensa. Ativa-a explicitamente para voltar a ouvir."))
            }
            guard currentConfig.isEnabled else {
                return .failure(.unsupported("A palavra de ativação está desativada. O microfone não foi aberto."))
            }
            guard currentConfig.isPortugalLocale else {
                return .failure(.unsupported("A palavra de ativação só é suportada em português de Portugal (pt-PT)."))
            }
            guard !currentConfig.phrases.isEmpty else {
                return .failure(.invalidInput("Não existe nenhuma frase de ativação válida configurada."))
            }
            guard hasMicrophonePermission else {
                disarmLocked()
                return .failure(.permissionDenied(.microphone))
            }
            bufferGeneration = preListenBuffer.beginSession()
            activeGeneration &+= 1
            if activeGeneration == 0 { activeGeneration = 1 }
            isArmedState = true
            return .success(activeGeneration)
        }
    }

    /// Disarms wake listening and wipes all buffered pre-roll PCM immediately.
    public func disarmAndWipe() {
        lock.withLock {
            disarmLocked()
        }
    }

    /// Revokes microphone eligibility, disarms, and wipes all buffered pre-roll PCM immediately.
    public func revokePermissionAndWipe() {
        lock.withLock {
            disarmLocked()
        }
    }

    /// Disarms, wipes all buffered pre-roll PCM and latches wake listening
    /// shut, for the session locking or ending. Unlike ``disarmAndWipe()``,
    /// nothing re-arms it afterwards but an explicit activation:
    /// ``allowExplicitArm()`` first, then ``arm(hasMicrophonePermission:)``.
    /// Unlocking alone reopens nothing.
    public func suspendAndDisarm() {
        lock.withLock {
            isSuspendedState = true
            disarmLocked()
        }
    }

    /// Lets a later explicit ``arm(hasMicrophonePermission:)`` arm wake
    /// listening again. It arms and opens nothing by itself.
    public func allowExplicitArm() {
        lock.withLock {
            isSuspendedState = false
        }
    }

    /// Buffers an audio chunk into the pre-listen ring only while armed and matching the active generation.
    @discardableResult
    public func ingestAudio(_ chunk: AudioChunk, generation: UInt64) -> Bool {
        lock.withLock {
            guard isArmedState, !isSuspendedState, currentConfig.isEligibleToArm, generation == activeGeneration else {
                return false
            }
            return preListenBuffer.append(chunk, generation: bufferGeneration)
        }
    }

    /// Evaluates a recognized transcript against the PT-PT wake phrases.
    public func evaluateTranscript(_ text: String, generation: UInt64, isFinal: Bool = true) -> WindowsWakeMatchResult {
        lock.withLock {
            guard currentConfig.isEnabled else { return .disabled }
            guard currentConfig.isPortugalLocale else { return .rejectedLocale(currentConfig.locale) }
            guard isArmedState, !isSuspendedState, generation == activeGeneration else { return .notArmed }
            switch detector.evaluate(text, isFinal: isFinal) {
            case .match(let phrase, let request):
                return .matched(phrase: phrase, request: request)
            case .pending:
                return .pending
            case .noMatch:
                return .noMatch
            }
        }
    }

    /// Consumes and wipes buffered pre-roll audio for the active generation upon wake trigger.
    public func consumePreListenAudio(generation: UInt64) -> [AudioChunk] {
        lock.withLock {
            guard isArmedState, !isSuspendedState, generation == activeGeneration else { return [] }
            return preListenBuffer.drain(generation: bufferGeneration)
        }
    }
}
