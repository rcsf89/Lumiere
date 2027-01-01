import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
@testable import LumiereRuntime
@testable import LumiereTestSupport

// Actual VoicePipeline and coordinator, with deterministic synthetic PCM and
// held event delivery only. No device, service or operating-system actions.
private let lifecycleFormat = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
private func lifecycleChunk(_ n: UInt64, amplitude: Int16 = 12000) -> AudioChunk {
    var sample = amplitude.littleEndian
    let bytes = Data(bytes: &sample, count: 2)
    return AudioChunk(format: lifecycleFormat, data: Data((0..<160).flatMap { _ in bytes }), hostTimeNanos: n)
}
private final class LifecycleInput: AudioInput, @unchecked Sendable {
    private let lock = NSLock()
    private var current: AsyncThrowingStream<AudioChunk, Error>.Continuation?
    private var starts = 0
    private var emitted = 0
    var emittedCount: Int { lock.withLock { emitted } }
    let level = AsyncStream<Float> { _ in }
    var startCount: Int { lock.withLock { starts } }
    func start(_ config: AudioInputConfiguration) async throws -> AsyncThrowingStream<AudioChunk, Error> {
        let pair = AsyncThrowingStream<AudioChunk, Error>.makeStream()
        lock.withLock { current = pair.continuation; starts += 1 }
        return pair.stream
    }
    func emit(_ c: AudioChunk) {
        let target = lock.withLock { () -> AsyncThrowingStream<AudioChunk, Error>.Continuation? in
            if current != nil { emitted += 1 }
            return current
        }
        target?.yield(c)
    }
    func stop() async {
        let old = lock.withLock { () -> AsyncThrowingStream<AudioChunk, Error>.Continuation? in
            defer { current = nil }; return current
        }
        old?.finish()
    }
}
private final class LifecycleTTS: TextToSpeechProvider, @unchecked Sendable {
    let id = ProviderID(rawValue: "held-tts")
    let kind = ProviderKind.textToSpeech
    let displayName = "Held TTS fixture"
    let capabilities: Set<Capability> = [.textToSpeech]
    func synthesize(_ text: String, voice: String?, locale: String) -> AsyncThrowingStream<AudioChunk, Error> {
        AsyncThrowingStream { c in c.yield(lifecycleChunk(0)); c.onTermination = { _ in } }
    }
}
private final class LifecycleClock: VoicePipelineClock, @unchecked Sendable {
    private let lock = NSLock()
    private let base = ContinuousClock.now
    private var offset = Duration.zero
    var now: ContinuousClock.Instant { lock.withLock { base.advanced(by: offset) } }
    func advance() { lock.withLock { offset += .milliseconds(90) } }
    func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}
private actor HeldLifecycleDelivery {
    private var queue: [VoiceOpeningEvent] = []
    private var waiter: CheckedContinuation<VoiceOpeningEvent?, Never>?
    private var closed = false
    private(set) var requests = 0
    func next() async -> VoiceOpeningEvent? {
        requests += 1
        if closed { return nil }
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }
    func release(_ receipts: [VoiceOpeningEvent]) {
        guard !closed else { return }
        queue.append(contentsOf: receipts)
        if let waiter, !queue.isEmpty {
            self.waiter = nil
            waiter.resume(returning: queue.removeFirst())
        }
    }
    func close() {
        closed = true; queue.removeAll()
        waiter?.resume(returning: nil); waiter = nil
    }
}
// The coordinator's real monitor consumes this controlled transport. The test
// holds actual source events before delivery, and awaiting the next iterator
// request acknowledges that the preceding handler returned.
private final class HeldLifecyclePort: OpeningScopedVoiceEvents, @unchecked Sendable {
    let source: VoicePipeline
    let delivery = HeldLifecycleDelivery()
    let openingEvents: AsyncStream<VoiceOpeningEvent>
    let events: AsyncStream<VoiceEvent>
    let errors: AsyncStream<LumiereError>
    let openingFailures: AsyncStream<VoiceOpeningFailure>
    init(_ source: VoicePipeline) async {
        self.source = source; self.events = await source.events; self.errors = await source.errors
        openingFailures = source.openingFailures
        let delivery = self.delivery
        openingEvents = AsyncStream(unfolding: { await delivery.next() }, onCancel: { Task { await delivery.close() } })
    }
    func startListening(locale: String, format: AudioFormat) async throws { try await source.startListening(locale: locale, format: format) }
    func startListening(locale: String, format: AudioFormat, captureID: UUID) async throws {
        try await source.startListening(locale: locale, format: format, captureID: captureID)
    }
    func startScopedListening(locale: String, format: AudioFormat, captureID: UUID?, openingID: UUID) async throws {
        try await source.startScopedListening(locale: locale, format: format, captureID: captureID, openingID: openingID)
    }
    func stopScopedListening(openingID: UUID) async { await source.stopScopedListening(openingID: openingID) }
    func stopListening() async { await source.stopListening() }
    func speak(_ text: String, voice: String?, locale: String) async throws { try await source.speak(text, voice: voice, locale: locale) }
    func stopSpeaking() async { await source.stopSpeaking() }
}
private actor LifecycleLevelAcks {
    private(set) var count = 0
    func heard() { count += 1 }
}
private struct LifecycleBench {
    let input = LifecycleInput(), clock = LifecycleClock(), output = FakeAudioOutput(), time = ManualTimeSource()
    let active = SessionActivityFlag()
    let router = FakeTurnRouter(routeHandler: { _, _ in
        try await Task.sleep(for: .seconds(60))
        return .ignore
    })
    let voice: VoicePipeline
    let port: HeldLifecyclePort
    let coordinator: SessionCoordinator
    let timing: TimingCollector
    let acks: LifecycleLevelAcks
    let levelTask: Task<Void, Never>

    init(script: [Transcript] = [], explicitPolicy: Bool = false) async {
        voice = VoicePipeline(dependencies: .init(audioInput: input,
            speechToText: FakeSpeechToText(script: script, locales: ["pt-PT"]),
            textToSpeech: LifecycleTTS(), audioOutput: output, voiceInput: { VoiceInputSettings() }),
            configuration: .init(echoSuppressionWindow: .zero), clock: clock)
        port = await HeldLifecyclePort(voice)
        let active = self.active
        coordinator = SessionCoordinator(dependencies: .init(router: router,
            gate: FakeStepGate(), executor: FakeStepExecutor(), observer: FakeObserver(), voice: port,
            overlay: LoopFakeOverlay(), journal: ActionJournal(), eventBus: EventBus(),
            isSessionActive: { active.value }),
            configuration: .init(defaultLocale: "pt-PT",
                                 retiresScopedVoiceOnExplicitReplacement: explicitPolicy), timeSource: time.source)
        timing = await TimingCollector(coordinator: coordinator)
        let acks = LifecycleLevelAcks(), levels = await voice.level
        self.acks = acks
        levelTask = Task {
            for await _ in levels {
                if Task.isCancelled { break }
                await acks.heard()
            }
        }
        await coordinator.start()
    }
    func begin(ticket: UInt64?) async throws {
        await coordinator.beginListening(locale: "pt-PT", replyAdmission: ticket)
        try #require(await coordinator.state == .listening)
    }
    func release(_ events: [VoiceOpeningEvent]) async throws {
        try #require(await waitUntil { await port.delivery.requests >= 1 })
        let before = await port.delivery.requests
        await port.delivery.release(events)
        try #require(await waitUntil { await port.delivery.requests >= before + events.count })
    }
    func emitSpeech(at start: UInt64 = 0) {
        for i in 1...30 { input.emit(lifecycleChunk(start + UInt64(i) * 10_000_000)) }
    }
    func emitEndpoint(at start: UInt64 = 0) {
        emitSpeech(at: start)
        input.emit(lifecycleChunk(start + 400_000_000, amplitude: 0))
        input.emit(lifecycleChunk(start + 1_200_000_000, amplitude: 0))
    }
    func barge() async throws {
        // Consume every earlier RMS delivery before starting the reply, so
        // a buffered level from the previous utterance cannot acknowledge a
        // new loud sample or advance the fake barge clock too early.
        try #require(await waitUntil { await acks.count == input.emittedCount })
        let speaking = Task { try? await voice.speak("fixture-only", locale: "pt-PT") }
        defer { speaking.cancel() }
        try #require(await waitUntil { await output.isPlaying })
        for i in 1...3 {
            if i > 1 { clock.advance() }
            input.emit(lifecycleChunk(UInt64(i) * 100_000_000))
            try #require(await waitUntil { await acks.count == input.emittedCount })
            _ = await voice.isSpeakingNow
        }
        _ = await speaking.value
    }
    func close() async {
        levelTask.cancel()
        await port.delivery.close()
        await timing.stop()
        await coordinator.stop()
    }
}

@Suite("Opening-scoped microphone event provenance", .timeLimit(.minutes(1)))
struct VoiceOpeningLifecycleTests {
    @Test(arguments: [false, true])
    func formerOpeningCannotAffectFreshListeningOrTypedSuccessor(ticketed: Bool) async throws {
        let b = await LifecycleBench()
        defer { Task { await b.close() } }
        try await b.begin(ticket: ticketed ? 1 : nil)
        var source = b.voice.openingEvents.makeAsyncIterator()
        // A's real old barge, old speech onset and endpoint, in order.
        try await b.barge()
        var aEvents: [VoiceOpeningEvent] = []
        while let event = await source.next() {
            aEvents.append(event)
            if event.event == .bargeInDetected { break }
        }
        b.emitSpeech(at: 300_000_000)
        while let event = await source.next() {
            aEvents.append(event)
            if event.event == .userSpeechStarted { break }
        }
        await b.voice.finishUtterance()
        while let event = await source.next() {
            aEvents.append(event)
            if event.event == .endpointReached { break }
        }
        try #require(aEvents.contains { $0.event == .bargeInDetected })
        try #require(aEvents.contains { $0.event == .userSpeechStarted })
        try #require(aEvents.contains { $0.event == .endpointReached })
        let a = try #require(aEvents.first?.openingID)
        #expect(aEvents.allSatisfy { $0.openingID == a })
        await b.coordinator.interrupt(source: .ui)
        try await b.begin(ticket: ticketed ? 2 : nil)
        #expect(b.input.startCount == 2)
        try #require(await waitUntil { await b.timing.events.filter { $0.stage == .trigger }.count == 2 })
        let timings = await b.timing.events
        let bTurn = try #require(timings.last(where: { $0.stage == .trigger })?.turnID)
        // Old A cannot stamp B's clock or stop its newly opened input.
        try await b.release(aEvents)
        #expect(await b.coordinator.state == .listening)
        #expect(await b.voice.isListeningNow)
        #expect(await b.timing.events.filter { $0.turnID == bTurn && $0.stage == .speechEnded }.isEmpty)
        // A real B endpoint still reaches the clock, with no B transcript.
        b.emitEndpoint()
        var bEvents: [VoiceOpeningEvent] = []
        while let event = await source.next() {
            bEvents.append(event)
            if event.event == .endpointReached { break }
        }
        try #require(bEvents.contains { $0.event == .endpointReached })
        let fresh = try #require(bEvents.first?.openingID)
        #expect(fresh != a && bEvents.allSatisfy { $0.openingID == fresh })
        try await b.release(bEvents)
        try #require(await waitUntil { await b.timing.events.contains { $0.turnID == bTurn && $0.stage == .speechEnded } })
        // Hold one actual B barge event, too. A newly typed request retires
        // even B's microphone lifecycle, not just A's.
        try await b.barge()
        var heldCurrent: VoiceOpeningEvent?
        while let event = await source.next() {
            if event.event == .bargeInDetected { heldCurrent = event; break }
        }
        let bBarge = try #require(heldCurrent)
        #expect(bBarge.openingID == fresh)
        var request = LoopTestFixtures.transcript("explica o significado de teste", locale: "pt-PT")
        request.origin = .typed
        let typed = request
        let work = Task { await b.coordinator.runTurn(transcript: typed, objectiveAdmission: ticketed ? 3 : nil) }
        defer { work.cancel() }
        try #require(await waitUntil { await b.router.routedTranscripts.count == 1 })
        #expect(await b.coordinator.state == .thinking)
        try await b.release(aEvents + [bBarge])
        await b.coordinator.handleVoiceEvent(.bargeInDetected)
        #expect(await b.coordinator.state == .thinking)
        await b.close()
        _ = await work.value
    }

    @Test(arguments: [false, true], [false, true])
    func genuineCurrentBargeSurvivesItsOwnFinalButNotRevocation(ticketed: Bool, explicitPolicy: Bool) async throws {
        var request = LoopTestFixtures.asked("explica o significado de teste")
        request.locale = "pt-PT"
        let b = await LifecycleBench(script: [request], explicitPolicy: explicitPolicy)
        defer { Task { await b.close() } }
        try await b.begin(ticket: ticketed ? 1 : nil)
        var events = b.voice.openingEvents.makeAsyncIterator()
        b.emitEndpoint()
        var requestEvents: [VoiceOpeningEvent] = []
        while let event = await events.next() {
            requestEvents.append(event)
            if event.event == .endpointReached { break }
        }
        try #require(requestEvents.contains { if case .transcript = $0.event { true } else { false } })
        try await b.release(requestEvents)
        try #require(await waitUntil { await b.router.routedTranscripts.count == 1 })
        #expect(await b.coordinator.state == .thinking)
        // The actual current opening produced a final, so the turn generation
        // changed. A subsequent genuine barge from that same opening is valid.
        try await b.barge()
        var barge: VoiceOpeningEvent?
        while let event = await events.next() {
            if event.event == .bargeInDetected { barge = event; break }
        }
        let genuine = try #require(barge)
        #expect(genuine.openingID == requestEvents.first?.openingID)
        try await b.release([genuine])
        #expect(await b.coordinator.state == .interrupted)
        try await b.begin(ticket: ticketed ? 2 : nil)
        b.emitEndpoint()
        var newest: VoiceOpeningEvent?
        while let event = await events.next() {
            if event.event == .endpointReached { newest = event; break }
        }
        let revoked = try #require(newest)
        #expect(revoked.openingID != genuine.openingID)
        try #require(await waitUntil { await b.timing.events.filter { $0.stage == .trigger }.count == 2 })
        let lockTimings = await b.timing.events
        let revokedTurn = try #require(lockTimings.last(where: { $0.stage == .trigger })?.turnID)
        b.active.value = false
        try await b.release([revoked])
        b.active.value = true
        // A stale event rejected during lock cannot acquire a fresh epoch
        // just because the test boundary becomes available again.
        try await b.release([revoked])
        #expect(await b.coordinator.state == .listening)
        #expect(await b.timing.events.filter { $0.turnID == revokedTurn && $0.stage == .speechEnded }.isEmpty)
        await b.close()
    }
}
