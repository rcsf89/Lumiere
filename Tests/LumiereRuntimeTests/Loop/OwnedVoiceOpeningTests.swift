import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
@testable import LumiereRuntime
@testable import LumiereTestSupport

private let ownedFormat = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
private func ownedChunk(_ nanos: UInt64, amplitude: Int16 = 0) -> AudioChunk {
    var sample = amplitude.littleEndian
    let bytes = Data(bytes: &sample, count: 2)
    return AudioChunk(format: ownedFormat, data: Data((0..<160).flatMap { _ in bytes }), hostTimeNanos: nanos)
}

/// An actual VoicePipeline uses this in-memory input. Its first stop may be
/// held to prove serialization of exact A retirement and a new B opening.
/// No recording device, real transcription endpoint or OS action is involved.
private final class OwnedVoiceInput: AudioInput, @unchecked Sendable {
    private let lock = NSLock()
    private var current: AsyncThrowingStream<AudioChunk, Error>.Continuation?
    private var closing: AsyncThrowingStream<AudioChunk, Error>.Continuation?
    private var starts = 0, stops = 0
    private let holdFirstStop: LoopLatch?
    let level = AsyncStream<Float> { _ in }
    init(holdFirstStop: LoopLatch? = nil) { self.holdFirstStop = holdFirstStop }
    var startCount: Int { lock.withLock { starts } }
    var stopCount: Int { lock.withLock { stops } }
    func start(_ config: AudioInputConfiguration) async throws -> AsyncThrowingStream<AudioChunk, Error> {
        let pair = AsyncThrowingStream<AudioChunk, Error>.makeStream()
        lock.withLock { current = pair.continuation; starts += 1 }
        return pair.stream
    }
    @discardableResult
    func emit(_ c: AudioChunk, duringHeldStop: Bool = false) -> Bool {
        guard let target = lock.withLock({ duringHeldStop ? closing : current }) else { return false }
        target.yield(c)
        return true
    }
    func failCurrent() {
        lock.withLock { current }?.finish(throwing: LumiereError.providerUnavailable("fixture-only failure"))
    }
    func stop() async {
        let (old, hold) = lock.withLock { () -> (AsyncThrowingStream<AudioChunk, Error>.Continuation?, Bool) in
            let active = current
            current = nil
            stops += 1
            if stops == 1 { closing = active }
            return (active, stops == 1)
        }
        if hold { await holdFirstStop?.enterAndWait() }
        old?.finish()
        if hold { lock.withLock { closing = nil } }
    }
}

/// Only records the actual opening UUIDs and the exact retirements the
/// coordinator invokes. Every operation and event remains the real pipeline.
private final class ObservedOwnedVoicePort: OpeningScopedVoiceEvents, @unchecked Sendable {
    let source: VoicePipeline
    let events: AsyncStream<VoiceEvent>
    let errors: AsyncStream<LumiereError>
    let openingEvents: AsyncStream<VoiceOpeningEvent>
    let openingFailures: AsyncStream<VoiceOpeningFailure>
    private let lock = NSLock()
    private var ready: [UUID] = [], retired: [UUID] = []
    private var genericStops = 0
    var readyIDs: [UUID] { lock.withLock { ready } }
    var retiredIDs: [UUID] { lock.withLock { retired } }
    var genericStopCount: Int { lock.withLock { genericStops } }
    init(_ source: VoicePipeline) async {
        self.source = source; self.events = await source.events; self.errors = await source.errors
        openingEvents = source.openingEvents; openingFailures = source.openingFailures
    }
    func startListening(locale: String, format: AudioFormat) async throws {
        try await source.startListening(locale: locale, format: format)
    }
    func startListening(locale: String, format: AudioFormat, captureID: UUID) async throws {
        try await source.startListening(locale: locale, format: format, captureID: captureID)
    }
    func startScopedListening(locale: String, format: AudioFormat, captureID: UUID?, openingID: UUID) async throws {
        try await source.startScopedListening(locale: locale, format: format, captureID: captureID, openingID: openingID)
        lock.withLock { ready.append(openingID) }
    }
    func stopScopedListening(openingID: UUID) async {
        lock.withLock { retired.append(openingID) }
        await source.stopScopedListening(openingID: openingID)
    }
    func stopListening() async {
        lock.withLock { genericStops += 1 }
        await source.stopListening()
    }
    func speak(_ text: String, voice: String?, locale: String) async throws {
        try await source.speak(text, voice: voice, locale: locale)
    }
    func speak(_ text: String, voice: String?, locale: String, permission: ReplySpeechPermission) async throws {
        try await source.speak(text, voice: voice, locale: locale, permission: permission)
    }
    func stopSpeaking() async { await source.stopSpeaking() }
}

private struct OwnedVoiceBench {
    let input: OwnedVoiceInput
    let voice: VoicePipeline
    let port: ObservedOwnedVoicePort
    let stt: FakeSpeechToText
    let coordinator: SessionCoordinator
    let time = ManualTimeSource()

    init(script: [Transcript] = [], router: FakeTurnRouter = FakeTurnRouter { _, _ in .ignore },
         holdFirstStop: LoopLatch? = nil, followUp: Bool = false, explicitPolicy: Bool = true) async {
        input = OwnedVoiceInput(holdFirstStop: holdFirstStop)
        stt = FakeSpeechToText(script: script, locales: ["pt-PT"])
        voice = VoicePipeline(dependencies: .init(audioInput: input, speechToText: stt, voiceInput: { VoiceInputSettings() }))
        port = await ObservedOwnedVoicePort(voice)
        coordinator = SessionCoordinator(dependencies: .init(router: router,
            gate: FakeStepGate(), executor: FakeStepExecutor(), observer: FakeObserver(), voice: port,
            overlay: LoopFakeOverlay(), journal: ActionJournal(), eventBus: EventBus()),
            configuration: .init(defaultLocale: "pt-PT", reopenListeningOnAsk: followUp,
                retiresScopedVoiceOnExplicitReplacement: explicitPolicy), timeSource: time.source)
        await coordinator.start()
    }
    func listen(_ ticket: UInt64?) async throws {
        await coordinator.beginListening(locale: "pt-PT", replyAdmission: ticket)
        try #require(await coordinator.state == .listening)
        try #require(await voice.isListeningNow)
    }
    func sayOneRequest() {
        for i in 1...30 { input.emit(ownedChunk(UInt64(i) * 10_000_000, amplitude: 12000)) }
        input.emit(ownedChunk(400_000_000))
        input.emit(ownedChunk(1_200_000_000))
    }
    func close() async { await coordinator.stop() }
}

@Suite("Exact owned scoped microphone retirement on explicit Windows request replacement", .timeLimit(.minutes(1)))
struct OwnedVoiceOpeningTests {
    @Test(arguments: [false, true])
    func typedSuccessorAndIdleStopCloseAAndAllowFreshB(ticketed: Bool) async throws {
        let b = await OwnedVoiceBench()
        defer { Task { await b.close() } }
        try await b.listen(ticketed ? 1 : nil)
        let a = try #require(b.port.readyIDs.first)
        #expect(await b.coordinator.hasOpenVoiceRequest)
        var typed = LoopTestFixtures.transcript("pedido de teste", locale: "pt-PT")
        typed.origin = .typed
        await b.coordinator.runTurn(transcript: typed, objectiveAdmission: ticketed ? 2 : nil)
        #expect(await b.coordinator.state == .idle)
        #expect(await !b.voice.isListeningNow)
        #expect(await !b.coordinator.hasOpenVoiceRequest)
        #expect(b.port.retiredIDs == [a])
        #expect(b.port.genericStopCount == 0)
        #expect(b.input.startCount == 1 && b.input.stopCount == 1)
        await b.coordinator.interrupt(source: .ui)
        await b.coordinator.interrupt(source: .ui)
        #expect(b.port.retiredIDs == [a] && b.input.stopCount == 1)
        let oldSession = try #require(await b.stt.createdSessions().first)
        let previous = oldSession.appendedChunks().count
        #expect(!b.input.emit(ownedChunk(10_000_000))) // old stream is really closed
        #expect(oldSession.appendedChunks().count == previous)
        try await b.listen(ticketed ? 3 : nil)
        let fresh = try #require(b.port.readyIDs.last)
        #expect(fresh != a && b.input.startCount == 2 && b.input.stopCount == 1)
        // An explicitly delayed exact A cleanup cannot touch B.
        await b.voice.stopScopedListening(openingID: a)
        #expect(await b.voice.isListeningNow)
        #expect(b.input.stopCount == 1)
        // A genuine current B failure retires B and updates the state.
        b.input.failCurrent()
        try #require(await waitUntil { await b.coordinator.state == .error })
        #expect(await !b.voice.isListeningNow)
        #expect(await !b.coordinator.hasOpenVoiceRequest)
        #expect(b.input.stopCount == 2)
        await b.close()
    }

    @Test(arguments: [false, true])
    func idleExplicitStopAwaitsOriginalAAndCannotStopSuccessor(ticketed: Bool) async throws {
        let latch = LoopLatch()
        var request = LoopTestFixtures.asked("explica o significado de teste")
        request.locale = "pt-PT"
        let b = await OwnedVoiceBench(script: [request], holdFirstStop: latch)
        defer { Task { await latch.open(); await b.close() } }
        try await b.listen(ticketed ? 1 : nil)
        let a = try #require(b.port.readyIDs.first)
        b.sayOneRequest()
        try #require(await waitUntil { await b.coordinator.state == .idle })
        // Ordinary voice behavior is deliberately unchanged; independent
        // physical ownership must remain visible and block false idle proofs.
        #expect(await b.voice.isListeningNow)
        #expect(await b.coordinator.hasOpenVoiceRequest)
        #expect(await !b.coordinator.isIdleForTraining)
        let stopping = Task { await b.coordinator.interrupt(source: .ui) }
        defer { stopping.cancel() }
        try #require(await latch.waitUntilEntered())
        #expect(await b.coordinator.hasOpenVoiceRequest) // exact retirement still pending
        #expect(await !b.voice.isListeningNow) // generation fenced before driver stop returned
        let old = try #require(await b.stt.createdSessions().first)
        let before = old.appendedChunks().count
        _ = b.input.emit(ownedChunk(1_300_000_000), duringHeldStop: true)
        // B explicitly arrives while A's non-cooperative fake driver is
        // retiring. It must not open ahead of the same tracked retirement.
        let opening = Task { await b.coordinator.beginListening(locale: "pt-PT", replyAdmission: ticketed ? 2 : nil) }
        defer { opening.cancel() }
        try #require(await waitUntil { await b.coordinator.isStartingOrListening })
        #expect(b.input.startCount == 1)
        #expect(b.port.retiredIDs == [a])
        await latch.open()
        await stopping.value
        await opening.value
        #expect(old.appendedChunks().count == before)
        #expect(b.port.retiredIDs == [a] && b.port.genericStopCount == 0)
        #expect(b.input.startCount == 2 && b.input.stopCount == 1)
        #expect(await b.coordinator.state == .listening)
        #expect(await b.voice.isListeningNow)
        #expect(await b.coordinator.hasOpenVoiceRequest)
        let fresh = try #require(b.port.readyIDs.last)
        #expect(fresh != a)
        await b.coordinator.interrupt(source: .ui)
        #expect(b.port.retiredIDs == [a, fresh])
        #expect(await !b.voice.isListeningNow)
        #expect(await !b.coordinator.hasOpenVoiceRequest)
        await b.close()
    }

    @Test
    func legitimateSpokenFollowUpClosesKnownAThenOpensB() async throws {
        var request = LoopTestFixtures.asked("procura a data do exemplo")
        request.locale = "pt-PT"
        let router = FakeTurnRouter { _, _ in
            .planner(stream: makePlannedStream([.control(.ask("Qual é a data?"))]))
        }
        let b = await OwnedVoiceBench(script: [request], router: router, followUp: true)
        defer { Task { await b.close() } }
        try await b.listen(1)
        let a = try #require(b.port.readyIDs.first)
        b.sayOneRequest()
        try #require(await waitUntil {
            let state = await b.coordinator.state
            return b.port.readyIDs.count == 2 && state == .listening
        })
        let fresh = try #require(b.port.readyIDs.last)
        #expect(fresh != a && b.port.retiredIDs == [a])
        #expect(b.input.startCount == 2 && b.input.stopCount == 1)
        #expect(await b.voice.isListeningNow)
        await b.coordinator.interrupt(source: .ui)
        #expect(b.port.retiredIDs == [a, fresh])
        #expect(await !b.voice.isListeningNow)
        await b.close()
    }

    @Test
    func legacyPolicyKeepsItsExistingGenericStopPath() async throws {
        let b = await OwnedVoiceBench(explicitPolicy: false)
        defer { Task { await b.close() } }
        try await b.listen(nil)
        await b.coordinator.interrupt(source: .ui)
        #expect(b.port.retiredIDs.isEmpty)
        #expect(b.port.genericStopCount == 1)
        #expect(await !b.voice.isListeningNow)
        await b.close()
    }
}
