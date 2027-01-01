import Foundation
import Dispatch
import CWinNative
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereRuntime

// Never derive a selection from the first/default device. A missing, corrupt,
// deleted or unavailable preference leaves text input available.
enum WindowsMicrophonePreference {
    static let key = "Lumiere.captureEndpointID"
    static func storedID() -> String {
        guard let id = UserDefaults.standard.object(forKey: key) as? String,
              id.utf8.count <= 2048,
              !id.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return "" }
        return id
    }
    static func available(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 2048 &&
            !id.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
            lumiere_win_selected_microphone_available(id) != 0
    }
}

/// Persistent broadcast of capture RMS levels. Lives on
/// `WindowsAudioInput` (not per-capture) so subscribers attached before
/// `start()` or across restarts keep receiving levels.
private final class LevelBroadcast: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [Foundation.UUID: AsyncStream<Float>.Continuation] = [:]

    func subscribe() -> AsyncStream<Float> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = Foundation.UUID()
            continuation.onTermination = { [weak self] _ in
                self?.lock.withLock {
                    _ = self?.continuations.removeValue(forKey: id)
                }
            }
            lock.withLock {
                continuations[id] = continuation
            }
        }
    }

    func broadcast(_ level: Float) {
        let targets = lock.withLock { Array(continuations.values) }
        for continuation in targets {
            continuation.yield(level)
        }
    }

    func finishAll() {
        let targets = lock.withLock { () -> [AsyncStream<Float>.Continuation] in
            let all = Array(continuations.values)
            continuations.removeAll()
            return all
        }
        for continuation in targets {
            continuation.finish()
        }
    }
}

/// WASAPI input. Start, native teardown and generation changes all run on the
/// same queue, never on a WASAPI callback thread or the UI thread.
public final class WindowsAudioInput: AudioInput, @unchecked Sendable {
    private final class CaptureContext: @unchecked Sendable {
        let chunks: AsyncThrowingStream<AudioChunk, Error>.Continuation
        let levels: LevelBroadcast
        let echoCanceller: WindowsEchoCanceller?
        init(
            _ chunks: AsyncThrowingStream<AudioChunk, Error>.Continuation,
            _ levels: LevelBroadcast,
            _ echoCanceller: WindowsEchoCanceller? = nil
        ) {
            self.chunks = chunks
            self.levels = levels
            self.echoCanceller = echoCanceller
        }
    }

    private let lifecycle = DispatchQueue(label: "lumiere.wasapi.capture")
    private let levels = LevelBroadcast()
    private let hookLock = NSLock()
    /// The suspension latch, set and cleared only on the lifecycle queue (in
    /// call order with every start), read from any thread. While it is set,
    /// no start opens the microphone: unlocking, `stop()` and a start that
    /// was already on its way change nothing. Only
    /// ``allowExplicitStart()`` clears it, and clearing it opens nothing.
    private let suspensionLock = NSLock()
    private var suspended = false

    /// Whether the suspension latch is set. It lags a just-enqueued
    /// ``suspendAndStop()``/``allowExplicitStart()`` until the lifecycle
    /// queue reaches it, which is what keeps the order with pending starts.
    public var isSuspended: Bool { suspensionLock.withLock { suspended } }
    private var echoCanceller: WindowsEchoCanceller?
    // Only the lifecycle queue mutates these fields. The retained context
    // outlives every callback, including on failure or cancellation.
    private var active: (id: Foundation.UUID, handle: UnsafeMutableRawPointer, box: CaptureContext)?

    public init() {}

    /// Attaches or detaches an optional `WindowsEchoCanceller` applied to captured PCM chunks.
    /// Defaults to `nil` (no processing, preserving exact existing behavior).
    public func setEchoCanceller(_ canceller: WindowsEchoCanceller?) {
        hookLock.withLock { echoCanceller = canceller }
    }
    deinit {
        if let active {
            // The final Swift reference can be dropped on a callback thread.
            // Transfer teardown, including ownership of the context, to the queue.
            let address = UInt(bitPattern: active.handle)
            let box = active.box
            lifecycle.async {
                if let handle = UnsafeMutableRawPointer(bitPattern: address) {
                    lumiere_win_audio_input_stop(handle)
                }
                box.chunks.finish()
            }
        }
    }
    public var level: AsyncStream<Float> { levels.subscribe() }

    public func start(_ config: AudioInputConfiguration) async throws -> AsyncThrowingStream<AudioChunk, Error> {
        try Task.checkCancellation()
        guard !WindowsPermissionsProvider().microphoneConsentDenied() else {
            throw LumiereError.providerUnavailable("microphone-denied")
        }
        let request = WindowsSpeechCancellation()
        let id = Foundation.UUID()
        do {
            return try await SpeechDeadline.run(.seconds(10)) { [self] in
                try await withTaskCancellationHandler {
                    try await openInput(config, id: id, request: request)
                } onCancel: { request.cancel() }
            }
        } catch {
            // The deadline can win after native start succeeds but before
            // the stream reaches its owner. Retire only this opening.
            request.cancel()
            retire(id)
            if (error as? LumiereError) == .providerUnavailable("voice-timeout") {
                throw VoiceInputFailureReason.microphoneUnavailable.error
            }
            throw error
        }
    }

    private func openInput(_ config: AudioInputConfiguration, id: Foundation.UUID, request: WindowsSpeechCancellation) async throws -> AsyncThrowingStream<AudioChunk, Error> {
        try Task.checkCancellation()
        let rate = config.format?.sampleRate ?? 16_000
        let channels = config.format?.channelCount ?? 1
        guard rate.isFinite, (8000...192000).contains(rate), rate.rounded() == rate,
              (1...8).contains(channels), config.format?.encoding != .pcmFloat32 else {
            throw LumiereError.invalidInput("O formato do microfone não é compatível.")
        }
        let stream: AsyncThrowingStream<AudioChunk, Error> = try await withCheckedThrowingContinuation { pending in
            lifecycle.async { [self] in
                // Checked here, on the queue, not at the call: a suspension
                // enqueued before this start wins over it, and one enqueued
                // after it stops what this start opened.
                guard !request.isCancelled else {
                    pending.resume(throwing: CancellationError())
                    return
                }
                guard !self.isSuspended else {
                    pending.resume(throwing: LumiereError.providerUnavailable(
                        "O microfone está suspenso. Ativa-o explicitamente para voltar a ouvir."
                    ))
                    return
                }
                self.stopActive()
                let aec = self.hookLock.withLock { self.echoCanceller }
                aec?.resetForDeviceOrSessionChange()
                let pair = AsyncThrowingStream<AudioChunk, Error>.makeStream(bufferingPolicy: .bufferingOldest(128))
                let box = CaptureContext(pair.continuation, self.levels, aec)
                pair.continuation.onTermination = { [weak self] _ in self?.retire(id) }
                guard !request.isCancelled else {
                    pair.continuation.finish()
                    pending.resume(throwing: CancellationError())
                    return
                }
                guard let handle = lumiere_win_audio_input_start(
                    WindowsMicrophonePreference.storedID(), Int32(rate), Int32(channels), Self.chunkCallback, Self.errorCallback,
                    Unmanaged.passUnretained(box).toOpaque()
                ) else {
                    pair.continuation.finish()
                    pending.resume(throwing: VoiceInputFailureReason.microphoneUnavailable.error)
                    return
                }
                self.active = (id, handle, box)
                guard !request.isCancelled else {
                    self.stopActive()
                    pending.resume(throwing: CancellationError())
                    return
                }
                pending.resume(returning: pair.stream)
            }
        }
        if Task.isCancelled {
            retire(id)
            throw CancellationError()
        }
        return stream
    }

    public func stop() async {
        await withCheckedContinuation { pending in
            lifecycle.async { self.stopActive(); pending.resume() }
        }
    }

    /// Ends the microphone and latches it shut, without waiting: the latch
    /// and the stop are enqueued together on the lifecycle queue, behind
    /// any start already on its way (which the stop then closes) and ahead
    /// of every later start (which the latch then refuses). For the session
    /// locking or ending; nothing but ``allowExplicitStart()`` undoes it,
    /// so unlocking alone never reopens the microphone.
    public func suspendAndStop() {
        lifecycle.async { [self] in
            suspensionLock.withLock { suspended = true }
            stopActive()
        }
    }

    /// Lets a later explicit ``start(_:)`` open the microphone again.
    /// Enqueued like the suspension, so it cannot overtake a stop still on
    /// its way, and it opens nothing by itself: the next start is whoever
    /// the person explicitly activates.
    public func allowExplicitStart() {
        lifecycle.async { [self] in
            suspensionLock.withLock { suspended = false }
        }
    }

    private func retire(_ id: Foundation.UUID) {
        lifecycle.async { [weak self] in
            guard let self, self.active?.id == id else { return }
            self.stopActive()
        }
    }

    private func stopActive() {
        guard let old = active else { return }
        active = nil
        // Never join the capture thread from inside its own callback.
        lumiere_win_audio_input_stop(old.handle)
        old.box.chunks.finish()
    }

    private static let chunkCallback: lumiere_win_audio_chunk_callback = { samples, sampleCount, rms, sampleRate, channels, context in
        guard let samples, let context else { return }
        let box = Unmanaged<CaptureContext>.fromOpaque(context).takeUnretainedValue()
        let format = AudioFormat(sampleRate: Double(sampleRate), channelCount: Int(channels), encoding: .pcmInt16)
        let data = Data(bytes: UnsafeRawPointer(samples), count: Int(sampleCount) * MemoryLayout<Int16>.size)
        let rawChunk = AudioChunk(format: format, data: data, hostTimeNanos: DispatchTime.now().uptimeNanoseconds)
        let chunk = box.echoCanceller.map { $0.process(microphoneChunk: rawChunk).chunk } ?? rawChunk
        switch box.chunks.yield(chunk) {
        case .enqueued: box.levels.broadcast(rms)
        case .terminated: break
        default:
            // Never interpret a partial utterance when the consumer falls behind.
            box.chunks.finish(throwing: VoiceInputFailureReason.captureInterrupted.error)
        }
    }

    private static let errorCallback: lumiere_win_audio_error_callback = { code, _, context in
        guard let context else { return }
        let box = Unmanaged<CaptureContext>.fromOpaque(context).takeUnretainedValue()
        if code == 11 {
            box.chunks.finish(throwing: VoiceInputFailureReason.captureInterrupted.error)
        } else {
            box.chunks.finish(throwing: LumiereError.system(operation: "audio.input", code: code))
        }
    }
}

/// WASAPI shared-mode playback. Accepts `.pcmInt16` chunks directly and
/// converts `.pcmFloat32` to Int16; the output handle opens lazily on the
/// first chunk's format.
public final class WindowsAudioOutput: ReplyScopedAudioOutput, @unchecked Sendable {
    // One slot per utterance. Publishing, interrupting and withdrawing a
    // native handle are ordered by this lock; close never races a stale stop.
    private final class Playback: @unchecked Sendable {
        let permission: ReplySpeechPermission
        init(permission: ReplySpeechPermission) { self.permission = permission }
        var handle: UnsafeMutableRawPointer?
        var interrupted = false
        var drained = false
    }
    public typealias ReferenceSink = @Sendable (AudioChunk) -> Void

    private let lock = NSLock()
    private var current: Playback?
    private var referenceSink: ReferenceSink?
    private var echoCanceller: WindowsEchoCanceller?

    public init() {}

    /// Registers an optional sink receiving each played `AudioChunk` as far-end echo reference
    /// (for example `{ canceller.ingestReference($0) }`). Defaults to `nil`.
    public func setReferenceSink(_ sink: ReferenceSink?) {
        lock.withLock { referenceSink = sink }
    }

    /// The built-in canceller is ordered with the native playback slot, so
    /// an interrupted writer cannot publish old reference into a new reply.
    public func setEchoCanceller(_ canceller: WindowsEchoCanceller?) {
        lock.withLock {
            echoCanceller?.resetForDeviceOrSessionChange()
            echoCanceller = canceller
        }
    }

    public var isPlaying: Bool {
        get async { lock.withLock { current?.handle != nil && current?.interrupted == false } }
    }

    /// Requires lock. The owner thread polls the atomic stop flag even when
    /// writing or draining; it never tries to acquire this Swift lock.
    private func interruptLocked(_ slot: Playback) {
        guard !slot.interrupted else { return }
        slot.interrupted = true
        if let handle = slot.handle { lumiere_win_audio_output_stop(handle) }
        if current === slot { echoCanceller?.resetForDeviceOrSessionChange() }
    }

    public func play(_ chunks: AsyncThrowingStream<AudioChunk, Error>) async throws {
        try await play(chunks, permission: .unrestricted)
    }

    /// The shell calls this on the selecting thread, before waiting for a coordinator Task.
    /// A delayed notification can never stop a newer output slot with a fresh ticket.
    public func stopRevokedReply() {
        lock.withLock {
            if let slot = current, !slot.permission.isCurrent, let handle = slot.handle {
                lumiere_win_audio_output_request_stop(handle)
            }
        }
    }

    /// The actor cleanup follows the synchronous flag. Recheck the slot's own
    /// ticket here; a new answer may have started while this call was queued.
    public func stopRevokedOutput() async {
        lock.withLock { if let slot = current, !slot.permission.isCurrent { interruptLocked(slot) } }
    }

    public func play(_ chunks: AsyncThrowingStream<AudioChunk, Error>, permission: ReplySpeechPermission) async throws {
        try Task.checkCancellation()
        let slot = Playback(permission: permission)
        let admitted = lock.withLock {
            guard permission.isCurrent else { return false }
            if let previous = current { interruptLocked(previous) }
            else { echoCanceller?.resetForDeviceOrSessionChange() }
            current = slot
            return true
        }
        guard admitted else { return }
        defer {
            let mine = lock.withLock { () -> UnsafeMutableRawPointer? in
                let h = slot.handle
                slot.handle = nil
                if current === slot {
                    if !slot.drained && !slot.interrupted { echoCanceller?.resetForDeviceOrSessionChange() }
                    current = nil
                }
                return h
            }
            if let mine { lumiere_win_audio_output_close(mine) }
        }
        try await withTaskCancellationHandler {
            var opened: UnsafeMutableRawPointer?
            var format: AudioFormat?
            for try await chunk in chunks {
                guard !Task.isCancelled, permission.isCurrent, lock.withLock({ !slot.interrupted }) else { return }
                if chunk.data.isEmpty { continue }
                let f = chunk.format
                let bytesPerSample = f.encoding == .pcmInt16 ? 2 : 4
                guard f.sampleRate.isFinite, f.sampleRate >= 8000, f.sampleRate <= 192000,
                      f.sampleRate.rounded(.towardZero) == f.sampleRate,
                      (1...8).contains(f.channelCount), chunk.data.count <= 4 * 1024 * 1024,
                      chunk.data.count % (f.channelCount * bytesPerSample) == 0,
                      format == nil || format == f else {
                    throw LumiereError.invalidInput("O formato do som da resposta não é suportado.")
                }
                if opened == nil {
                    guard let handle = lumiere_win_audio_output_open(Int32(f.sampleRate), Int32(f.channelCount)) else {
                        throw LumiereError.system(operation: "audio.output.open", code: 0)
                    }
                    let accepted = lock.withLock {
                        guard current === slot, !slot.interrupted, permission.isCurrent else { return false }
                        slot.handle = handle
                        return true
                    }
                    guard accepted else { lumiere_win_audio_output_close(handle); return }
                    opened = handle
                    format = f
                }
                guard let handle = opened else { return }
                let samples = Self.int16Samples(from: chunk)
                guard permission.isCurrent, !Task.isCancelled else { return }
                let written = samples.withUnsafeBufferPointer {
                    lumiere_win_audio_output_write(handle, $0.baseAddress, $0.count)
                }
                if written != samples.count {
                    if Task.isCancelled || lock.withLock({ slot.interrupted }) { return }
                    throw LumiereError.system(operation: "audio.output.write", code: 0)
                }
                let sink = lock.withLock { () -> ReferenceSink? in
                    guard current === slot, !slot.interrupted else { return nil }
                    echoCanceller?.ingestReference(chunk)
                    return referenceSink
                }
                sink?(chunk)
            }
            // Drain only at natural completion. Interruption/invalid output
            // must discard pending samples rather than replay the old tail.
            if let opened, !Task.isCancelled, permission.isCurrent, lock.withLock({ !slot.interrupted }) {
                let result = lumiere_win_audio_output_drain(opened)
                guard result == 1 else {
                    if Task.isCancelled || lock.withLock({ slot.interrupted }) { return }
                    // Defer closes this endpoint and resets the echo reference.
                    // A subsequent explicit reply opens the current default device;
                    // never replay an uncertain tail on a different device.
                    throw LumiereError.system(operation: "audio.output.drain", code: result)
                }
                lock.withLock {
                    if current === slot, !slot.interrupted { slot.drained = true }
                }
            }
        } onCancel: { [self] in
            lock.withLock { interruptLocked(slot) }
        }
    }

    public func stop() async {
        lock.withLock { if let slot = current { interruptLocked(slot) } }
    }

    /// Decodes a chunk's PCM payload to host-order Int16 samples.
    private static func int16Samples(from chunk: AudioChunk) -> [Int16] {
        let bytes = [UInt8](chunk.data)
        switch chunk.format.encoding {
        case .pcmInt16:
            var out = [Int16](repeating: 0, count: bytes.count / 2)
            for index in out.indices {
                out[index] = Int16(bitPattern: UInt16(bytes[index * 2]) | (UInt16(bytes[index * 2 + 1]) << 8))
            }
            return out
        case .pcmFloat32:
            var out = [Int16](repeating: 0, count: bytes.count / 4)
            for index in out.indices {
                let offset = index * 4
                let bits = UInt32(bytes[offset])
                    | (UInt32(bytes[offset + 1]) << 8)
                    | (UInt32(bytes[offset + 2]) << 16)
                    | (UInt32(bytes[offset + 3]) << 24)
                let raw = Float(bitPattern: bits)
                let value = raw.isFinite ? max(-1.0, min(1.0, raw)) : 0
                out[index] = Int16(value * 32_767)
            }
            return out
        }
    }
}

/// The native engines poll this while generating audio. It contains no text
/// and never reaches a device, microphone, disk or network.
private final class WindowsSpeechCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    func cancel() { lock.withLock { stopped = true } }
    var isCancelled: Bool { lock.withLock { stopped } }
    static let poll: lumiere_win_speech_cancelled = { context in
        guard let context else { return 1 }
        return Unmanaged<WindowsSpeechCancellation>.fromOpaque(context).takeUnretainedValue().isCancelled ? 1 : 0
    }
}

/// Local Windows speech synthesis, produced off the UI thread in PCM16 mono.
public final class WindowsSapiTextToSpeechProvider: TextToSpeechProvider, @unchecked Sendable {
    public let id = ProviderID(rawValue: "windows-sapi-tts")
    public let kind: ProviderKind = .textToSpeech
    public let displayName = "Voz local do Windows"
    /// `.audioOutput` is not a Capability case; textToSpeech is the
    /// capability this provider satisfies.
    public let capabilities: Set<Capability> = [.textToSpeech]

    private let portugalVoiceID: String?
    public init(portugalVoiceID: String? = WindowsSapiPortugalPreference.storedID()) {
        self.portugalVoiceID = portugalVoiceID
    }

    public func synthesize(_ text: String, voice: String?, locale: String) -> AsyncThrowingStream<AudioChunk, Error> {
        let portugal = WindowsSapiPortugalPreference.isPortugal(locale)
        let explicit = voice.flatMap { $0.isEmpty ? nil : $0 }
        let requested = explicit ?? (portugal ? portugalVoiceID : nil) ?? ""
        return AsyncThrowingStream { continuation in
            let cancellation = WindowsSpeechCancellation()
            continuation.onTermination = { why in
                if case .cancelled = why { cancellation.cancel() }
            }
            guard !text.utf8.contains(0), text.utf8.count <= 256 * 1024 else {
                continuation.finish(throwing: LumiereError.invalidInput("A resposta não pode ser lida na íntegra. Continua disponível por escrito."))
                return
            }
            guard requested.isEmpty || WindowsSapiPortugalVoices.valid(requested, maxBytes: 2048) else {
                continuation.finish(throwing: LumiereError.invalidInput("A voz local selecionada já não é válida."))
                return
            }
            DispatchQueue.global().async {
                guard !cancellation.isCancelled else { continuation.finish(throwing: CancellationError()); return }
                // Held strongly by this closure for every synchronous native callback.
                let context = Unmanaged.passUnretained(cancellation).toOpaque()
                let poll = WindowsSpeechCancellation.poll
                var samples: UnsafeMutablePointer<Int16>?
                var sampleCount = 0
                var sampleRate: Int32 = 0
                let status: Int32 = text.withCString { textPointer in
                    locale.withCString { localePointer in
                        requested.withCString { tokenPointer in
                            if portugal && (requested.isEmpty || requested.hasPrefix("winrt:")) {
                                let modern = lumiere_win_onecore_portugal_synthesize(
                                    textPointer, requested.isEmpty ? nil : tokenPointer,
                                    poll, context, &samples, &sampleCount, &sampleRate
                                )
                                // An explicit choice is exact. Only automatic selection can
                                // consider another local engine; neither can select pt-BR.
                                if modern == 0 || modern == 4 || !requested.isEmpty { return modern }
                                if cancellation.isCancelled { return 4 }
                                let classic = lumiere_win_sapi_synthesize_interruptible(
                                    textPointer, localePointer, nil, poll, context, &samples, &sampleCount, &sampleRate
                                )
                                if classic == 0 || classic == 4 { return classic }
                                return modern == 3 && classic == 3 ? 3 : 2
                            }
                            return lumiere_win_sapi_synthesize_interruptible(
                                textPointer, locale.isEmpty ? nil : localePointer,
                                requested.isEmpty ? nil : tokenPointer, poll, context, &samples, &sampleCount, &sampleRate
                            )
                        }
                    }
                }
                if status == 4 {
                    continuation.finish(throwing: CancellationError()); return
                }
                if status == 3 {
                    continuation.finish(throwing: LumiereError.unsupported(
                        portugal
                            ? (requested.isEmpty
                                ? "Não foi encontrada uma voz local em português de Portugal. Podes adicioná-la nas definições de voz do Windows. A resposta continua disponível por escrito."
                                : "A voz portuguesa escolhida deixou de estar disponível. A resposta continua por escrito; não foi usada outra voz.")
                            : "A voz selecionada não está disponível. Podes continuar por escrito; não foi usada outra voz."
                    ))
                    return
                }
                guard status == 0, let samples, sampleCount > 0, sampleRate > 0 else {
                    continuation.finish(throwing: LumiereError.system(operation: "windows.localSpeech.synthesize", code: Int32(status)))
                    return
                }
                defer { lumiere_win_free(samples) }
                let format = AudioFormat(sampleRate: Double(sampleRate), channelCount: 1, encoding: .pcmInt16)
                let chunkSamples = max(1, Int(sampleRate) / 10) // ~100 ms per chunk
                var offset = 0
                while offset < sampleCount {
                    guard !cancellation.isCancelled else { continuation.finish(throwing: CancellationError()); return }
                    let count = min(chunkSamples, sampleCount - offset)
                    let data = Data(bytes: UnsafeRawPointer(samples.advanced(by: offset)), count: count * MemoryLayout<Int16>.size)
                    continuation.yield(AudioChunk(
                        format: format,
                        data: data,
                        hostTimeNanos: DispatchTime.now().uptimeNanoseconds
                    ))
                    offset += count
                }
                continuation.finish()
            }
        }
    }
}
