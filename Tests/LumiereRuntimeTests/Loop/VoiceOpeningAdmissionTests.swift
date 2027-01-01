import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
@testable import LumiereRuntime
@testable import LumiereTestSupport

/// No microphone, model, provider request or real audio. The real VoicePipeline
/// creates each session, and its real failure path receives this controlled error.
private final class OpeningFailureInput: AudioInput, @unchecked Sendable {
    private let lock = NSLock()
    private var current: AsyncThrowingStream<AudioChunk, Error>.Continuation?
    private var starts = 0
    let level = AsyncStream<Float> { _ in }
    var startCount: Int { lock.withLock { starts } }
    func start(_ config: AudioInputConfiguration) async throws -> AsyncThrowingStream<AudioChunk, Error> {
        let pair = AsyncThrowingStream<AudioChunk, Error>.makeStream()
        lock.withLock { current = pair.continuation; starts += 1 }
        return pair.stream
    }
    func failCurrent() {
        lock.withLock { current }?.finish(throwing: LumiereError.providerUnavailable("fixture-only input failure"))
    }
    func stop() async {
        let old = lock.withLock { () -> AsyncThrowingStream<AudioChunk, Error>.Continuation? in
            defer { current = nil }; return current
        }
        old?.finish()
    }
}

/// The receiver requests the next item only after the actual coordinator's
/// preceding failure handler completed. This is a delivery acknowledgement,
/// not a timed sleep used to assume that a delayed old event was ignored.
private actor HeldOpeningFailureDelivery {
    private var queue: [VoiceOpeningFailure] = []
    private var waiter: CheckedContinuation<VoiceOpeningFailure?, Never>?
    private var closed = false
    private(set) var requests = 0
    func next() async -> VoiceOpeningFailure? {
        requests += 1
        if closed { return nil }
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }
    func release(_ failure: VoiceOpeningFailure) {
        guard !closed else { return }
        if let waiter { self.waiter = nil; waiter.resume(returning: failure) }
        else { queue.append(failure) }
    }
    func close() {
        closed = true; queue.removeAll()
        waiter?.resume(returning: nil); waiter = nil
    }
}

private final class HeldOpeningFailurePort: OpeningScopedVoiceCapture, @unchecked Sendable {
    let source: VoicePipeline
    let delivery = HeldOpeningFailureDelivery()
    let events: AsyncStream<VoiceEvent>
    let errors = AsyncStream<LumiereError> { _ in }
    let openingFailures: AsyncStream<VoiceOpeningFailure>
    init(_ source: VoicePipeline) async {
        self.source = source; self.events = await source.events
        let delivery = self.delivery
        openingFailures = AsyncStream(unfolding: { await delivery.next() }, onCancel: { Task { await delivery.close() } })
    }
    func startListening(locale: String, format: AudioFormat) async throws {
        try await source.startListening(locale: locale, format: format)
    }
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

@Suite("Opening-scoped actual VoicePipeline readiness and delayed failure admission")
struct VoiceOpeningAdmissionTests {
    private let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)
    private func pipeline(_ input: OpeningFailureInput) -> VoicePipeline {
        VoicePipeline(dependencies: .init(audioInput: input,
            speechToText: FakeSpeechToText(script: [], locales: ["pt-PT"]), voiceInput: { VoiceInputSettings() }))
    }

    @Test(.timeLimit(.minutes(1)))
    func objectiveReadinessRequiresTheRequestedActualCapture() async throws {
        let input = OpeningFailureInput(), voice = pipeline(input)
        let a = UUID(), b = UUID()
        try await voice.startListening(locale: "pt-PT", format: format, captureID: a)
        #expect(await voice.isListeningForCapture(a))
        await #expect(throws: CancellationError.self) {
            try await voice.startListening(locale: "pt-PT", format: format, captureID: b)
        }
        #expect(input.startCount == 1)
        #expect(await voice.isListeningForCapture(a))
        #expect(await !voice.isListeningForCapture(b))
        try await voice.startListening(locale: "pt-PT", format: format, captureID: a)
        #expect(input.startCount == 1) // same capture remains idempotent
        await voice.stopListening()
        try await voice.startListening(locale: "pt-PT", format: format, captureID: b)
        #expect(input.startCount == 2)
        #expect(await voice.isListeningForCapture(b))
        await voice.stopListening()
    }

    @Test(.timeLimit(.minutes(1)))
    func scopedReadinessAndCleanupCannotRetireAnotherOpening() async throws {
        let input = OpeningFailureInput(), voice = pipeline(input)
        let a = UUID(), b = UUID()
        // Separate opening token does not change ordinary (nil) objective provenance.
        try await voice.startScopedListening(locale: "pt-PT", format: format, captureID: nil, openingID: a)
        await #expect(throws: CancellationError.self) {
            try await voice.startScopedListening(locale: "pt-PT", format: format, captureID: nil, openingID: b)
        }
        await voice.stopScopedListening(openingID: b)
        #expect(await voice.isListeningForOpening(a, captureID: nil))
        #expect(input.startCount == 1)
        await voice.stopScopedListening(openingID: a)
        try await voice.startScopedListening(locale: "pt-PT", format: format, captureID: nil, openingID: b)
        #expect(await voice.isListeningForOpening(b, captureID: nil))
        #expect(input.startCount == 2)
        await voice.stopScopedListening(openingID: a)
        #expect(await voice.isListeningForOpening(b, captureID: nil))
        await voice.stopScopedListening(openingID: b)
    }

    @Test(.timeLimit(.minutes(1)))
    func legacyFakeStillReceivesItsExistingBareErrorStream() async throws {
        let fake = FakeVoiceIO()
        let harness = LoopTestHarness(router: FakeTurnRouter { _, _ in .ignore }, voice: fake)
        await harness.coordinator.start(monitorVoice: false)
        await harness.coordinator.beginListening(locale: "pt-PT")
        #expect(await harness.coordinator.state == .listening)
        await fake.emitError(.providerUnavailable("fixture-only legacy failure"))
        try #require(await waitUntil { await harness.coordinator.state == .error })
        #expect(await fake.startListeningCount == 1)
        await harness.coordinator.stop()
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func queuedOldFailureCannotChangeFreshListeningButCurrentFailureStillDoes(ticketed: Bool) async throws {
        let input = OpeningFailureInput(), voice = pipeline(input)
        let port = await HeldOpeningFailurePort(voice), time = ManualTimeSource()
        let coordinator = SessionCoordinator(dependencies: .init(router: FakeTurnRouter { _, _ in .ignore },
            gate: FakeStepGate(), executor: FakeStepExecutor(), observer: FakeObserver(), voice: port,
            overlay: LoopFakeOverlay(), journal: ActionJournal(), eventBus: EventBus()),
            configuration: SessionCoordinatorConfiguration(defaultLocale: "pt-PT"), timeSource: time.source)
        await coordinator.start(monitorVoice: false)
        defer { Task { await port.delivery.close(); await coordinator.stop() } }
        await coordinator.beginListening(locale: "pt-PT", replyAdmission: ticketed ? 1 : nil)
        #expect(await coordinator.state == .listening)
        var failures = voice.openingFailures.makeAsyncIterator()
        // Real VoicePipeline tears A down and emits its original opening ID.
        input.failCurrent()
        let failedA = try #require(await failures.next())
        #expect(await !voice.isListeningNow)
        await coordinator.interrupt(source: .ui)
        await coordinator.beginListening(locale: "pt-PT", replyAdmission: ticketed ? 2 : nil)
        #expect(await coordinator.state == .listening)
        #expect(await voice.isListeningNow)
        #expect(input.startCount == 2)
        // Actual error monitor processes the held A event and awaits its next
        // item. The old pre-fix bare wire put this fresh UI into .error.
        await port.delivery.release(failedA)
        try #require(await waitUntil { await port.delivery.requests >= 2 })
        #expect(await coordinator.state == .listening)
        #expect(await voice.isListeningNow)
        // Even explicit legacy delivery cannot bypass the scoped source's fence.
        await coordinator.handleVoiceFailure(failedA.error)
        #expect(await coordinator.state == .listening)
        // A genuine error from B still retires B and updates the UI.
        input.failCurrent()
        let failedB = try #require(await failures.next())
        #expect(failedB.openingID != failedA.openingID)
        await port.delivery.release(failedB)
        try #require(await waitUntil { await coordinator.state == .error })
        #expect(await !voice.isListeningNow)
        #expect(input.startCount == 2)
        await port.delivery.close()
        await coordinator.stop()
    }
}
