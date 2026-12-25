import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
@testable import LumiereWindows

// MARK: - Deterministic Test Helpers

private func makeLCGSignal(count: Int, seed: UInt64 = 0x5EED_1234, amplitude: Float = 0.45) -> [Float] {
    var state = seed
    var out = [Float](repeating: 0, count: count)
    for i in 0..<count {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let normalized = Float(Int32(bitPattern: UInt32(truncatingIfNeeded: state >> 32))) / Float(Int32.max)
        out[i] = normalized * amplitude
    }
    return out
}

private func applyRoomEcho(reference: [Float], taps: [(delay: Int, gain: Float)]) -> [Float] {
    var out = [Float](repeating: 0, count: reference.count)
    for n in 0..<reference.count {
        var acc: Float = 0
        for tap in taps where n >= tap.delay {
            acc += tap.gain * reference[n - tap.delay]
        }
        out[n] = acc
    }
    return out
}

private func eventuallyWindows(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<1_000 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return await condition()
}

private func makePCM16Chunk(byteCount: Int, fill: UInt8, hostTimeNanos: UInt64 = 1) -> AudioChunk {
    let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
    return AudioChunk(format: format, data: Data(repeating: fill, count: byteCount), hostTimeNanos: hostTimeNanos)
}

private final class MockTTSProvider: TextToSpeechProvider, @unchecked Sendable {
    let id = ProviderID(rawValue: "mock-pt-tts")
    let kind: ProviderKind = .textToSpeech
    let displayName = "Mock PT-PT TTS"
    let capabilities: Set<Capability> = [.textToSpeech]

    private let lock = NSLock()
    private var _spokenTexts: [String] = []
    private var _spokenLocales: [String] = []
    private var failOnCallIndex: Int?
    private var callCount = 0

    init(failOnCallIndex: Int? = nil) {
        self.failOnCallIndex = failOnCallIndex
    }

    var spokenTexts: [String] { lock.withLock { _spokenTexts } }
    var spokenLocales: [String] { lock.withLock { _spokenLocales } }

    func synthesize(_ text: String, voice: String?, locale: String) -> AsyncThrowingStream<AudioChunk, Error> {
        let shouldFail: Bool = lock.withLock {
            let idx = callCount
            callCount += 1
            _spokenTexts.append(text)
            _spokenLocales.append(locale)
            return failOnCallIndex == idx
        }
        return AsyncThrowingStream { continuation in
            if shouldFail {
                continuation.finish(throwing: LumiereError.providerUnavailable("Falha simulada na síntese local."))
                return
            }
            continuation.yield(makePCM16Chunk(byteCount: 320, fill: 1))
            continuation.finish()
        }
    }
}

private final class MockAudioOutput: AudioOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var _stopCount = 0
    private var _playedChunks = 0
    private var onPlayChunk: (@Sendable (Int) async -> Void)?

    init(onPlayChunk: (@Sendable (Int) async -> Void)? = nil) {
        self.onPlayChunk = onPlayChunk
    }

    var stopCount: Int { lock.withLock { _stopCount } }
    var playedChunks: Int { lock.withLock { _playedChunks } }
    var isPlaying: Bool { get async { false } }

    func play(_ chunks: AsyncThrowingStream<AudioChunk, Error>) async throws {
        for try await _ in chunks {
            let index = lock.withLock { () -> Int in
                _playedChunks += 1
                return _playedChunks
            }
            if let hook = onPlayChunk {
                await hook(index)
            }
        }
    }

    func stop() async {
        lock.withLock { _stopCount += 1 }
    }
}

// MARK: - 1. NLMS Acoustic Echo Canceller Tests

@Suite("Windows NLMS Echo Canceller")
struct WindowsEchoCancellerTests {
    @Test func attenuatesSyntheticCorrelatedEcho() {
        let config = WindowsEchoCancellerConfiguration(
            sampleRate: 16_000,
            filterLength: 64,
            stepSize: 0.4,
            regularization: 1e-4
        )
        let aec = WindowsEchoCanceller(configuration: config)

        let totalSamples = 4_096
        let blockSize = 256
        let reference = makeLCGSignal(count: totalSamples, seed: 101, amplitude: 0.5)
        let echo = applyRoomEcho(reference: reference, taps: [(delay: 6, gain: 0.55), (delay: 14, gain: 0.25)])

        var lastReport = WindowsEchoCancellationReport(
            microphoneRMS: 0, referenceRMS: 0, residualRMS: 0, estimatedEchoRMS: 0,
            attenuationDB: 0, doubleTalkDetected: false, didResetForDivergence: false, adaptedSamples: 0
        )

        var offset = 0
        while offset < totalSamples {
            let end = min(totalSamples, offset + blockSize)
            let micBlock = Array(echo[offset..<end])
            let refBlock = Array(reference[offset..<end])
            let (_, report) = aec.process(microphone: micBlock, reference: refBlock)
            lastReport = report
            offset = end
        }

        #expect(!lastReport.didResetForDivergence)
        #expect(lastReport.attenuationDB > 12.0)
        #expect(lastReport.residualRMS < lastReport.microphoneRMS * 0.25)
    }

    @Test func doubleTalkFreezesAdaptationAndPreservesNearEndSpeech() {
        let config = WindowsEchoCancellerConfiguration(
            sampleRate: 16_000,
            filterLength: 48,
            stepSize: 0.35,
            doubleTalkThreshold: 1.15
        )
        let aec = WindowsEchoCanceller(configuration: config)

        // Phase 1: converge on pure echo.
        let warmupSamples = 3_072
        let refWarmup = makeLCGSignal(count: warmupSamples, seed: 202, amplitude: 0.3)
        let echoWarmup = applyRoomEcho(reference: refWarmup, taps: [(delay: 5, gain: 0.5)])
        _ = aec.process(microphone: echoWarmup, reference: refWarmup)
        let weightsBeforeDoubleTalk = aec.currentWeights

        // Phase 2: inject strong near-end speech on top of far-end echo.
        let dtCount = 512
        let refDT = makeLCGSignal(count: dtCount, seed: 303, amplitude: 0.25)
        let echoDT = applyRoomEcho(reference: refDT, taps: [(delay: 5, gain: 0.5)])
        let nearEndSpeech = (0..<dtCount).map { i -> Float in
            0.75 * Float(Foundation.sin(Double(i) * 0.19))
        }
        let mixedMic = zip(echoDT, nearEndSpeech).map(+)

        let (output, report) = aec.process(microphone: mixedMic, reference: refDT)
        let weightsAfterDoubleTalk = aec.currentWeights

        #expect(report.doubleTalkDetected)
        #expect(!report.didResetForDivergence)
        #expect(report.residualRMS > 0.35) // Near-end speech preserved
        #expect(output.count == dtCount)

        // Check learned echo tap stayed intact rather than collapsing during double-talk.
        #expect(abs(weightsAfterDoubleTalk[5] - weightsBeforeDoubleTalk[5]) < 0.15)
    }

    @Test func divergenceAndDeviceResetClearFilterStateSafely() {
        let aec = WindowsEchoCanceller(configuration: .init(filterLength: 32))
        let ref = makeLCGSignal(count: 1024, seed: 404, amplitude: 0.4)
        let echo = applyRoomEcho(reference: ref, taps: [(delay: 4, gain: 0.6)])
        _ = aec.process(microphone: echo, reference: ref)
        #expect(aec.currentWeights.contains { abs($0) > 0.1 })

        // Non-finite input triggers divergence guard and safe reset.
        var badMic = [Float](repeating: 0.1, count: 64)
        badMic[10] = .nan
        let (safeOut, badReport) = aec.process(microphone: badMic, reference: Array(ref.prefix(64)))
        #expect(badReport.didResetForDivergence)
        #expect(aec.divergenceResetCount == 1)
        #expect(aec.currentWeights.allSatisfy { $0 == 0 })
        #expect(safeOut.allSatisfy { $0 == 0 })

        // Device/session reset advances generation and clears queued reference audio.
        let genBefore = aec.sessionGeneration
        aec.ingestReference(samples: Array(ref.prefix(128)))
        #expect(aec.queuedReferenceSampleCount == 128)
        aec.resetForDeviceOrSessionChange()
        #expect(aec.sessionGeneration == genBefore + 1)
        #expect(aec.queuedReferenceSampleCount == 0)
        #expect(aec.divergenceResetCount == 0)
    }
}

// MARK: - 2. Pre-Listen Ring Buffer & PT-PT Opt-In Wake Word Tests

@Suite("Windows Pre-Listen Ring Buffer and PT-PT Wake Word")
struct WindowsWakeAndPreListenTests {
    @Test func ringBufferEnforcesCapacityWrapAroundAndWipesOnRevoke() {
        let buffer = WindowsPreListenRingBuffer(maxBytes: 1_024, maxChunks: 8)
        // Disarmed buffer rejects all audio.
        #expect(!buffer.append(makePCM16Chunk(byteCount: 256, fill: 1), generation: 0))
        #expect(buffer.bufferedByteCount == 0)

        let gen = buffer.beginSession()
        #expect(buffer.isArmed)
        #expect(buffer.append(makePCM16Chunk(byteCount: 512, fill: 1, hostTimeNanos: 1), generation: gen))
        #expect(buffer.append(makePCM16Chunk(byteCount: 512, fill: 2, hostTimeNanos: 2), generation: gen))
        #expect(buffer.bufferedByteCount == 1_024)

        // Appending a 3rd 512-byte chunk wraps around and evicts chunk #1.
        #expect(buffer.append(makePCM16Chunk(byteCount: 512, fill: 3, hostTimeNanos: 3), generation: gen))
        #expect(buffer.bufferedByteCount == 1_024)
        let snap = buffer.snapshot(generation: gen)
        #expect(snap.count == 2)
        #expect(snap[0].hostTimeNanos == 2)
        #expect(snap[1].hostTimeNanos == 3)

        // Stale generation is rejected.
        #expect(!buffer.append(makePCM16Chunk(byteCount: 256, fill: 4), generation: gen + 99))

        // Instant wipe on revoke/stop.
        buffer.revokeAndWipe()
        #expect(!buffer.isArmed)
        #expect(buffer.bufferedByteCount == 0)
        #expect(buffer.bufferedChunkCount == 0)
        #expect(buffer.snapshot(generation: gen).isEmpty)
        #expect(!buffer.append(makePCM16Chunk(byteCount: 256, fill: 5), generation: gen))
    }

    @Test func wakeWordIsDisabledByDefaultAndRequiresExplicitOptInAndPermission() {
        let controller = WindowsWakeAndPreListenController()
        #expect(!controller.configuration.isEnabled)
        #expect(!controller.canOpenMicrophone)
        #expect(controller.evaluateTranscript("Olá Lumière, abre o calendário", generation: 0) == .disabled)

        // Attempting to arm while disabled fails and never opens microphone.
        let armWhileDisabled = controller.arm(hasMicrophonePermission: true)
        if case .success = armWhileDisabled {
            Issue.record("Wake controller must never arm while disabled")
        }
        #expect(!controller.canOpenMicrophone)

        // Enabling without microphone permission still refuses to arm.
        controller.updateConfiguration(WindowsWakeConfiguration(isEnabled: true))
        let armWithoutPermission = controller.arm(hasMicrophonePermission: false)
        #expect(armWithoutPermission == .failure(.permissionDenied(.microphone)))
        #expect(!controller.canOpenMicrophone)
        #expect(controller.evaluateTranscript("Olá Lumière", generation: 0) == .notArmed)
    }

    @Test func staleWakeResultsAndWithdrawnPermissionCannotReactivateCapture() throws {
        let controller = WindowsWakeAndPreListenController(configuration: .init(isEnabled: true))
        let first = try controller.arm(hasMicrophonePermission: true).get()
        #expect(controller.ingestAudio(makePCM16Chunk(byteCount: 512, fill: 4), generation: first))
        #expect(controller.arm(hasMicrophonePermission: false) == .failure(.permissionDenied(.microphone)))
        #expect(!controller.canOpenMicrophone)
        #expect(controller.bufferedByteCount == 0)
        controller.updateConfiguration(.init(isEnabled: true, preListenMaxBytes: 1024))
        let next = try controller.arm(hasMicrophonePermission: true).get()
        #expect(next != first)
        #expect(controller.evaluateTranscript("Lumière", generation: first) == .notArmed)
        #expect(!controller.ingestAudio(makePCM16Chunk(byteCount: 512, fill: 3), generation: first))
        #expect(controller.ingestAudio(makePCM16Chunk(byteCount: 2048, fill: 6), generation: next))
        #expect(controller.bufferedByteCount == 1024)
    }

    @Test func wakeWordMatchesPortugalPhrasesAndRejectsNonPortugalLocale() {
        let ptConfig = WindowsWakeConfiguration(
            isEnabled: true,
            locale: "pt-PT",
            phrases: ["Lumière", "Olá Lumière"],
            sensitivity: .strict
        )
        let controller = WindowsWakeAndPreListenController(configuration: ptConfig)
        let armed = controller.arm(hasMicrophonePermission: true)
        guard case .success(let gen) = armed else {
            Issue.record("Expected opt-in PT-PT controller with permission to arm")
            return
        }
        #expect(controller.canOpenMicrophone)

        #expect(controller.ingestAudio(makePCM16Chunk(byteCount: 512, fill: 7), generation: gen))
        #expect(controller.bufferedByteCount == 512)

        let directMatch = controller.evaluateTranscript("Olá Lumière, abre o correio", generation: gen)
        #expect(directMatch == .matched(phrase: "Olá Lumière", request: "abre o correio"))

        let nameOnlyMatch = controller.evaluateTranscript("Lumière", generation: gen)
        #expect(nameOnlyMatch == .matched(phrase: "Lumière", request: nil))

        let unrelated = controller.evaluateTranscript("Bom dia, que horas são?", generation: gen)
        #expect(unrelated == .noMatch)

        // Switching to pt-BR immediately disarms, wipes audio, and rejects evaluation.
        controller.updateConfiguration(WindowsWakeConfiguration(isEnabled: true, locale: "pt-BR"))
        #expect(!controller.canOpenMicrophone)
        #expect(controller.bufferedByteCount == 0)
        #expect(controller.evaluateTranscript("Olá Lumière", generation: gen) == .rejectedLocale("pt-BR"))
    }

    /// Locking disarms and latches: unlocking, reloading the configuration,
    /// disarming again or permission coming back never re-arms. Only an
    /// explicit activation allows arming again, and allowing arms nothing.
    @Test func suspendLatchesWakeUntilExplicitActivation() throws {
        let controller = WindowsWakeAndPreListenController(configuration: .init(isEnabled: true))
        let first = try controller.arm(hasMicrophonePermission: true).get()
        #expect(controller.ingestAudio(makePCM16Chunk(byteCount: 512, fill: 4), generation: first))
        controller.suspendAndDisarm()
        #expect(controller.isSuspended)
        #expect(!controller.isArmed)
        #expect(!controller.canOpenMicrophone)
        #expect(controller.bufferedByteCount == 0)
        #expect(controller.evaluateTranscript("Olá Lumière", generation: first) == .notArmed)
        #expect(!controller.ingestAudio(makePCM16Chunk(byteCount: 512, fill: 5), generation: first))
        #expect(controller.consumePreListenAudio(generation: first).isEmpty)
        // Unlocking, in every shape it might come in, reopens nothing.
        if case .success = controller.arm(hasMicrophonePermission: true) {
            Issue.record("Wake must stay latched after suspending, permission or not")
        }
        controller.updateConfiguration(.init(isEnabled: true, preListenMaxBytes: 1024))
        controller.disarmAndWipe()
        controller.revokePermissionAndWipe()
        #expect(controller.isSuspended)
        if case .success = controller.arm(hasMicrophonePermission: true) {
            Issue.record("A configuration reload must not clear the suspension latch")
        }
        #expect(!controller.canOpenMicrophone)
        #expect(controller.bufferedByteCount == 0)
        // Explicit activation only allows arming; it arms and opens nothing.
        controller.allowExplicitArm()
        #expect(!controller.isSuspended)
        #expect(!controller.isArmed)
        #expect(!controller.canOpenMicrophone)
        #expect(controller.bufferedByteCount == 0)
        let next = try controller.arm(hasMicrophonePermission: true).get()
        #expect(next != first)
        #expect(controller.canOpenMicrophone)
        #expect(!controller.ingestAudio(makePCM16Chunk(byteCount: 512, fill: 6), generation: first),
                "the generation from before the lock stays stale")
        #expect(controller.ingestAudio(makePCM16Chunk(byteCount: 512, fill: 6), generation: next))
        #expect(controller.evaluateTranscript("Lumière", generation: next) == .matched(phrase: "Lumière", request: nil))
    }

    /// The device latch: a suspended input refuses every start without
    /// opening the microphone, `stop()` (unlocking) does not clear it, and
    /// allowing an explicit start opens nothing by itself.
    @Test func windowsAudioInputSuspensionLatchRefusesStarts() async {
        let input = WindowsAudioInput()
        let configuration = AudioInputConfiguration(
            format: AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16),
            voiceProcessing: false
        )
        input.suspendAndStop()
        #expect(await eventuallyWindows { input.isSuspended })
        await #expect(throws: LumiereError.self) { try await input.start(configuration) }
        await input.stop()
        #expect(input.isSuspended, "stopping, like unlocking, does not clear the latch")
        await #expect(throws: LumiereError.self) { try await input.start(configuration) }
        input.allowExplicitStart()
        #expect(await eventuallyWindows { !input.isSuspended },
                "allowing only clears the latch; no start was made, so nothing opened")
        input.suspendAndStop()
        #expect(await eventuallyWindows { input.isSuspended })
        await #expect(throws: LumiereError.self) { try await input.start(configuration) }
    }
}

// MARK: - 3. Speech Pause/Resume & PT-PT Guard Tests

@Suite("Windows Speech Pause/Resume State")
struct WindowsSpeechResumeStateTests {
    @Test func segmentsTextWithExactOffsetsAndResumesAtExactCharacterPosition() throws {
        let reply = "A versão 3.14 está pronta. Queres abrir o documento agora? Também posso guardar um resumo."
        let state = WindowsSpeechResumeState()

        let started = try state.begin(text: reply, locale: "pt-PT", voiceID: "winrt:pt-PT-Raquel")
        #expect(started.phase == .speaking)
        #expect(started.segments.count == 3)
        #expect(started.segments[0].text == "A versão 3.14 está pronta.")
        #expect(started.segments[1].text == "Queres abrir o documento agora?")
        #expect(started.segments[2].text == "Também posso guardar um resumo.")

        // Finish segment 0, then pause mid-way through segment 1 at exact character offset.
        let afterFirst = state.markSegmentCompleted(0)
        #expect(afterFirst.currentSegmentIndex == 1)
        #expect(afterFirst.currentCharacterOffset == started.segments[1].characterStartOffset)

        let midOffset = started.segments[1].characterStartOffset + 7 // after "Queres "
        let paused = state.pause(atCharacterOffset: midOffset)
        #expect(paused.phase == .paused)
        #expect(paused.canResume)
        #expect(paused.currentCharacterOffset == midOffset)
        #expect(paused.remainingText.hasPrefix("abrir o documento agora?"))

        // Resume continues from exact character offset without restarting segment 0 or 1.
        let resumed = try state.resume()
        #expect(resumed.segment.index == 1)
        #expect(resumed.textFromOffset == "abrir o documento agora?")
        #expect(resumed.snapshot.phase == .speaking)

        // Completing remaining segments finishes playback.
        _ = state.markSegmentCompleted(1)
        let done = state.markSegmentCompleted(2)
        #expect(done.phase == .completed)
        #expect(done.writtenReply == reply)
    }

    @Test func cancelClearsStateAndFailurePreservesWrittenReply() throws {
        let reply = "A resposta escrita não pode desaparecer se a voz falhar."
        let state = WindowsSpeechResumeState()
        _ = try state.begin(text: reply, locale: "pt-PT", voiceID: "")

        let failed = state.recordFailure("A voz portuguesa escolhida deixou de estar disponível.")
        #expect(failed.phase == .failed)
        #expect(failed.writtenReply == reply)
        #expect(failed.lastErrorMessage != nil)

        let cancelled = state.cancel()
        #expect(cancelled.phase == .cancelled)
        #expect(cancelled.writtenReply.isEmpty)
        #expect(cancelled.segments.isEmpty)
        #expect(cancelled.currentSegmentIndex == 0)
        #expect(cancelled.currentCharacterOffset == 0)
    }

    @Test func enforcesPortugalOnlyVoiceWithZeroFallbackToPtBrOrCloud() {
        let reply = "Este texto mantém-se disponível por escrito."
        let state = WindowsSpeechResumeState()

        #expect(throws: LumiereError.self) {
            try state.begin(text: reply, locale: "pt-BR", voiceID: "")
        }
        let brSnap = state.snapshot()
        #expect(brSnap.phase == .failed)
        #expect(brSnap.writtenReply == reply)

        #expect(throws: LumiereError.self) {
            try state.begin(text: reply, locale: "pt-PT", voiceID: "https://cloud.example/voice")
        }
        let cloudSnap = state.snapshot()
        #expect(cloudSnap.phase == .failed)
        #expect(cloudSnap.writtenReply == reply)
    }

    @Test func latePlaybackCancellationDoesNotCancelResumedSpeech() async throws {
        actor DelayedOutput: AudioOutput {
            let started: AsyncStream<Int>.Continuation
            var gates: [Int: CheckedContinuation<Void, Error>] = [:]
            var next = 0
            init(_ started: AsyncStream<Int>.Continuation) { self.started = started }
            var isPlaying: Bool { !gates.isEmpty }
            func play(_ chunks: AsyncThrowingStream<AudioChunk, Error>) async throws {
                let id = next
                next += 1
                try await withCheckedThrowingContinuation { (gate: CheckedContinuation<Void, Error>) in
                    gates[id] = gate
                    started.yield(id)
                }
            }
            func stop() async {} // simulate a device whose old completion is delivered late
            func finish(_ id: Int, cancelling: Bool) {
                guard let gate = gates.removeValue(forKey: id) else { return }
                if cancelling { gate.resume(throwing: CancellationError()) }
                else { gate.resume() }
            }
        }
        let (starts, signal) = AsyncStream<Int>.makeStream()
        var arrivals = starts.makeAsyncIterator()
        let out = DelayedOutput(signal)
        let state = WindowsSpeechResumeState()
        let control = WindowsResumableSpeechController(provider: MockTTSProvider(), output: out, state: state)
        let first = Task { try await control.speak("Bom dia.", locale: "pt-PT", voiceID: "") }
        let firstID = try #require(await arrivals.next())
        await control.pause()
        let resumed = Task { try await control.resume() }
        let resumedID = try #require(await arrivals.next())
        await out.finish(firstID, cancelling: true)
        try await first.value
        #expect(state.snapshot().phase == .speaking)
        await out.finish(resumedID, cancelling: false)
        try await resumed.value
        #expect(state.snapshot().phase == .completed)
        signal.finish()
    }

    @Test func asyncControllerPausesResumesAndPreservesWrittenReplyOnProviderError() async throws {
        let reply = "Primeira frase. Segunda frase. Terceira frase."
        let provider = MockTTSProvider()
        let state = WindowsSpeechResumeState()

        // Pause immediately after the first segment plays.
        let output = MockAudioOutput { playedCount in
            if playedCount == 1 {
                _ = state.pause()
            }
        }
        let controller = WindowsResumableSpeechController(provider: provider, output: output, state: state)

        try await controller.speak(reply, locale: "pt-PT", voiceID: "")
        // First segment was played, then state paused before advancing; resume finishes remaining segments.
        #expect(state.snapshot().phase == .paused)
        #expect(provider.spokenTexts == ["Primeira frase."])

        try await controller.resume()
        #expect(state.snapshot().phase == .completed)
        #expect(state.snapshot().writtenReply == reply)
        #expect(provider.spokenLocales.allSatisfy { $0 == "pt-PT" })

        // Verify failure preserves writtenReply.
        let failingProvider = MockTTSProvider(failOnCallIndex: 0)
        let failState = WindowsSpeechResumeState()
        let failController = WindowsResumableSpeechController(
            provider: failingProvider,
            output: MockAudioOutput(),
            state: failState
        )
        do {
            try await failController.speak(reply, locale: "pt-PT", voiceID: "")
            Issue.record("Expected synthesis failure to propagate")
        } catch {
            #expect(failState.snapshot().phase == .failed)
            #expect(failState.snapshot().writtenReply == reply)
        }
    }
}
