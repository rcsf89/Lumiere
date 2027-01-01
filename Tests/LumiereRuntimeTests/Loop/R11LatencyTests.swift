import Foundation
import Testing
import LumiereCore
import LumiereProviders
@testable import LumiereRuntime

@Suite("R11 privacy-preserving latency")
struct R11LatencyTests {
    @Test func percentilesUseNearestRankAndDoNotInventAnObservation() throws {
        let start = ContinuousClock.now
        var probe = SessionLatencyWindow(capacity: 25)
        for sample in 1...25 {
            let generation = UInt64(sample)
            probe.begin(generation: generation, at: start)
            probe.mark(.inputToRoute, generation: generation, at: start.advanced(by: .milliseconds(sample)))
            probe.mark(.inputToRoute, generation: generation, at: start.advanced(by: .seconds(20)))
            probe.end(generation: generation)
        }
        let snapshot = probe.snapshot()
        let routes = try #require(snapshot.metrics["inputToRoute"])
        #expect(routes.observed == 25 && routes.notObserved == 0)
        #expect(routes.p50Milliseconds == 13 && routes.p95Milliseconds == 24)
        let replies = try #require(snapshot.metrics["inputToReplySubmission"])
        #expect(replies.observed == 0 && replies.notObserved == 25)
        #expect(replies.p50Milliseconds == nil && replies.p95Milliseconds == nil)
    }

    @Test func eachNumericSlotHasItsOwnValueAndRingReuseClearsEverySlot() throws {
        let start = ContinuousClock.now
        var probe = SessionLatencyWindow(capacity: 1)
        probe.begin(generation: 1, at: start)
        let ordinary = SessionLatencyMetric.allCases.filter { $0 != .interruptEntryToGenerationFence }
        for (index, metric) in ordinary.enumerated() {
            probe.mark(metric, generation: 1, at: start.advanced(by: .milliseconds(index)))
            probe.mark(metric, generation: 1, at: start.advanced(by: .seconds(1)))
        }
        probe.interruptFenced(generation: 1, entered: start, fenced: start.advanced(by: .milliseconds(95)))
        let full = probe.snapshot()
        for (index, metric) in ordinary.enumerated() {
            #expect(full.metrics[metric.rawValue]?.p50Milliseconds == Double(index))
            #expect(full.metrics[metric.rawValue]?.observed == 1)
        }
        #expect(full.metrics["interruptEntryToGenerationFence"]?.p95Milliseconds == 95)
        probe.begin(generation: 2, at: start)
        let empty = probe.snapshot()
        for metric in SessionLatencyMetric.allCases {
            #expect(empty.metrics[metric.rawValue]?.observed == 0)
            #expect(empty.metrics[metric.rawValue]?.notObserved == 1)
            #expect(empty.metrics[metric.rawValue]?.p95Milliseconds == nil)
        }
    }

    @Test func ringWrapNeverMixesTurnsOrCountsALateReceipt() throws {
        let start = ContinuousClock.now
        var probe = SessionLatencyWindow(capacity: 2)
        probe.begin(generation: 1, at: start)
        probe.mark(.inputToRoute, generation: 1, at: start)
        probe.begin(generation: 2, at: start)
        probe.begin(generation: 3, at: start)
        probe.end(generation: 1) // abandoned task finishes late
        probe.mark(.inputToLocalEffectReceipt, generation: 2, at: start)
        probe.mark(.inputToRoute, generation: 3, at: start.advanced(by: .milliseconds(-1)))
        probe.mark(.inputToInitialRouterImage, generation: 3, at: start.advanced(by: .microseconds(125)))
        let grid = probe.snapshot()
        #expect(grid.retainedTurns == 2 && grid.capacity == 2)
        #expect(grid.metrics["inputToRoute"]?.observed == 0)
        #expect(grid.metrics["inputToLocalEffectReceipt"]?.observed == 0)
        #expect(grid.metrics["inputToInitialRouterImage"]?.p50Milliseconds == 0.125)
        #expect(SessionLatencyWindow(capacity: 0).snapshot().capacity == 1)
        #expect(SessionLatencyWindow(capacity: Int.max).snapshot().capacity == 256)
    }

    @Test func stopTimesTheFenceAndRejectsLateStages() throws {
        let start = ContinuousClock.now
        var probe = SessionLatencyWindow(capacity: 16)
        probe.begin(generation: 4, at: start)
        probe.mark(.interruptEntryToGenerationFence, generation: 4, at: start) // wrong clock origin
        probe.interruptFenced(generation: 3, entered: start, fenced: start)
        let entered = start.advanced(by: .seconds(17))
        probe.interruptFenced(generation: 4, entered: entered, fenced: entered.advanced(by: .microseconds(250)))
        probe.interruptFenced(generation: 4, entered: entered, fenced: entered.advanced(by: .seconds(1)))
        probe.mark(.inputToReplySubmission, generation: 4, at: entered)
        let grid = probe.snapshot()
        #expect(grid.metrics["interruptEntryToGenerationFence"]?.p95Milliseconds == 0.25)
        #expect(grid.metrics["inputToReplySubmission"]?.observed == 0)
    }

    @Test func imageMetricReadsOnlyPresenceNotDeferredPixels() async throws {
        let observer = FakeObserver()
        // The probe must never trigger encoding merely to measure that an image is
        // available. The fake router inspects no pixels and calls no provider.
        let image = ImagePayload(mimeType: "image/png", pixelWidth: 1, pixelHeight: 1) {
            Issue.record("measuring router image presence must not encode a frame")
            return Data()
        }
        let observation = ObservationUpdate(snapshot: LoopTestFixtures.snapshot(), image: image, generation: 1)
        await observer.setObservation(observation)
        let harness = LoopTestHarness(observer: observer, router: FakeTurnRouter { _, _ in .ignore })
        let c = harness.coordinator
        await c.beginLatencyDiagnostics()
        await c.runTurn(transcript: LoopTestFixtures.asked("pedido de observação"))
        let s = try #require(await c.latencyDiagnostics())
        #expect(s.metrics["inputToInitialRouterImage"]?.observed == 1)
        #expect(!image.isEncoded)
        await c.stop()
    }

    @Test func aDispatchIsNotAConfirmedEffect() async throws {
        for applied in [false, true] {
            let action = LoopTestFixtures.step(.openApplication(name: "Notas"), origin: .fastPath)
            let executor = FakeStepExecutor(customHandler: { step in
                ActionExecutionResult(step: step, outcome: .success, duration: .zero, effectApplied: applied)
            })
            let harness = LoopTestHarness(router: FakeTurnRouter { _, _ in .local(steps: [action]) }, executor: executor)
            let c = harness.coordinator
            await c.beginLatencyDiagnostics()
            await c.runTurn(transcript: LoopTestFixtures.asked("abre a aplicação de notas"))
            let s = try #require(await c.latencyDiagnostics())
            #expect(s.metrics["inputToActionDispatch"]?.observed == 1)
            #expect(s.metrics["inputToLocalEffectReceipt"]?.observed == (applied ? 1 : 0))
            await c.stop()
        }
    }

    // A real parser receiving synthetic generation events, with the strict
    // provider-end barrier enabled (as on Windows). No provider calls occur.
    private static func parsedAnswer(_ fragments: [String]) -> AsyncThrowingStream<PlannedStep, Error> {
        let events = AsyncStream<GenerationEvent> { continuation in
            for fragment in fragments { continuation.yield(.textDelta(fragment)) }
            continuation.yield(.finished(GenerationUsage(model: "synthetic", total: .zero)))
            continuation.finish()
        }
        var config = StreamingPlanParserConfiguration()
        config.waitsForProviderEnd = true
        return StreamingPlanParser(configuration: config).parse(events, snapshot: LoopTestFixtures.snapshot())
    }

    @Test func onlyAnAcceptedIncrementalPlannerReplyProducesThePreviewObservation() async throws {
        for kind in 0..<4 {
            let router = FakeTurnRouter { _, _ in
                switch kind {
                case 0:
                    // The real parser emits two incremental previews, then a confirmed final.
                    return .planner(stream: Self.parsedAnswer(["answer \"A", " little more", "\"\n"]))
                case 1:
                    // A complete first delta means there is no incremental preview at all.
                    return .planner(stream: Self.parsedAnswer(["answer \"Final only.\"\n"]))
                case 2:
                    // The local router uses this same terminal representation for arithmetic and time.
                    return .planner(stream: makePlannedStream([.control(.answer(PlannerAnswer(text: "4")))]))
                default:
                    return .local(steps: [], spokenReply: "Local answer.")
                }
            }
            let c = LoopTestHarness(router: router).coordinator
            await c.beginLatencyDiagnostics()
            await c.runTurn(transcript: LoopTestFixtures.asked("pedido fictício"))
            let s = try #require(await c.latencyDiagnostics())
            let preview = try #require(s.metrics["inputToFirstPlannerPreview"])
            #expect(preview.observed == (kind == 0 ? 1 : 0))
            #expect(preview.notObserved == (kind == 0 ? 0 : 1))
            #expect((preview.p50Milliseconds != nil) == (kind == 0))
            #expect(s.metrics["inputToReplySubmission"]?.observed == 1)
            await c.stop()
        }
    }

    @Test func nativeSupersessionBeforePreviewReceptionLeavesNoObservation() async throws {
        let latch = LoopLatch()
        let current = SessionActivityFlag()
        let router = FakeTurnRouter { _, _ in
            // The producer may run before the route reaches the actor: only the
            // actual consumed preview is a measurement, not these events.
            let parsed = Self.parsedAnswer(["answer \"First", " text\"\n"])
            await latch.enterAndWait()
            return .planner(stream: parsed)
        }
        let h = LoopTestHarness(router: router, replyAdmissionCurrent: { _ in current.value })
        let c = h.coordinator
        await c.beginLatencyDiagnostics()
        var typed = LoopTestFixtures.asked("pedido fictício")
        typed.origin = .typed
        let request = typed
        let turn = Task { await c.runTurn(transcript: request, objectiveAdmission: 17) }
        #expect(await latch.waitUntilEntered())
        // Native revoked the old reply ticket; its successor may not yet have
        // reached this actor. Do not assign the previews to this retired ticket.
        current.value = false
        await latch.open()
        await turn.value
        let s = try #require(await c.latencyDiagnostics())
        #expect(s.metrics["inputToFirstPlannerPreview"]?.observed == 0)
        #expect(s.metrics["inputToFirstPlannerPreview"]?.notObserved == 1)
        await c.stop()
    }

    @Test func anInterruptedRouterCannotRecordAReplyForThisTurn() async throws {
        let latch = LoopLatch()
        let router = FakeTurnRouter { _, _ in
            await latch.enterAndWait()
            return .planner(stream: Self.parsedAnswer(["answer \"Late", " response.\"\n"]))
        }
        let harness = LoopTestHarness(router: router)
        let c = harness.coordinator
        await c.beginLatencyDiagnostics()
        let turn = Task { await c.runTurn(transcript: LoopTestFixtures.asked("responde ao meu pedido")) }
        let entered = await latch.waitUntilEntered()
        #expect(entered)
        // Release even on an earlier assertion failure.
        let stop = Task { await c.interrupt(source: .escapeKey) }
        let fenced = await waitUntil {
            let s = await c.latencyDiagnostics()
            return s?.metrics["interruptEntryToGenerationFence"]?.observed == 1
        }
        await latch.open()
        await turn.value
        await stop.value
        #expect(fenced)
        let s = try #require(await c.latencyDiagnostics())
        #expect(s.metrics["inputToReplySubmission"]?.observed == 0)
        #expect(s.metrics["inputToFirstPlannerPreview"]?.observed == 0)
        #expect(s.metrics["inputToActionDispatch"]?.observed == 0)
        await c.stop()
    }

    private struct TestAdmission: SessionLatencyControlAdmission {
        let admitted: Bool
        func performIfCurrent(_ operation: () -> SessionLatencyControlResult) -> SessionLatencyControlResult? {
            admitted ? operation() : nil
        }
    }

    @Test func localControlNeverChangesABusyUnavailableOrRetiredCoordinator() async throws {
        let latch = LoopLatch()
        let live = SessionActivityFlag()
        let harness = LoopTestHarness(router: FakeTurnRouter { _, _ in
            await latch.enterAndWait()
            return .ignore
        }, isSessionActive: { live.value })
        let c = harness.coordinator
        let admitted = TestAdmission(admitted: true), denied = TestAdmission(admitted: false)
        #expect(await c.applyLatencyControl(.show, admission: admitted) == .disabled)
        #expect(await c.applyLatencyControl(.start, admission: denied) == .unavailable)
        #expect(await c.latencyDiagnostics() == nil)
        live.value = false
        #expect(await c.applyLatencyControl(.start, admission: admitted) == .unavailable)
        #expect(await c.latencyDiagnostics() == nil)
        live.value = true
        #expect(await c.applyLatencyControl(.start, admission: admitted) == .started)
        let task = Task { await c.runTurn(transcript: LoopTestFixtures.asked("pedido fictício")) }
        let entered = await latch.waitUntilEntered()
        #expect(entered)
        #expect(await c.applyLatencyControl(.stop, admission: admitted) == .unavailable)
        #expect(await c.applyLatencyControl(.show, admission: admitted) == .unavailable)
        await latch.open()
        await task.value
        let idle = await waitUntil { await c.isIdleForTraining }
        #expect(idle)
        let result = await c.applyLatencyControl(.show, admission: admitted)
        if case let .report(report) = result {
            #expect(report.retainedTurns == 1 && report.capacity == 128)
            #expect(report.metrics["inputToRoute"]?.observed == 1)
        } else { Issue.record("missing aggregate from a fresh idle diagnostic") }
        #expect(await c.applyLatencyControl(.stop, admission: denied) == .unavailable)
        #expect(await c.applyLatencyControl(.stop, admission: admitted) == .stopped)
        #expect(await c.latencyDiagnostics() == nil)
        #expect(await c.applyLatencyControl(.start, admission: admitted) == .started)
        await c.stop()
        #expect(await c.latencyDiagnostics() == nil)
        #expect(await c.applyLatencyControl(.start, admission: admitted) == .unavailable)
    }

    /// The normal test drives one real coordinator with synthetic ports. Opt-in QA
    /// runs 25 identical local-only fixtures and emits a bounded, aggregate-only JSON line.
    /// No credentials, real microphone, capture, network, or OS input are involved.
    @Test func syntheticPipelineBenchmark() async throws {
        let benchmark = ProcessInfo.processInfo.environment["LUMIERE_QA_R11_LATENCY"] == "1"
        let repetitions = benchmark ? 25 : 1
        let question = "qual é a capital da Austrália"
        let word = "Camberra."
        let plan: [PlannedStep] = [
            .answering(PlannerAnswer(text: "A capital é ")),
            .control(.answer(PlannerAnswer(text: word)))
        ]
        let harness = LoopTestHarness(router: FakeTurnRouter { _, _ in .planner(stream: makePlannedStream(plan)) })
        let coordinator = harness.coordinator
        #expect(await coordinator.latencyDiagnostics() == nil)
        await coordinator.beginLatencyDiagnostics(capacity: repetitions)
        for _ in 0..<repetitions {
            var request = LoopTestFixtures.transcript(question, locale: "pt-PT")
            request.origin = .typed
            await coordinator.runTurn(transcript: request)
        }
        let grid = try #require(await coordinator.latencyDiagnostics())
        #expect(grid.retainedTurns == repetitions)
        #expect(grid.metrics["inputToRoute"]?.observed == repetitions)
        #expect(grid.metrics["inputToFirstPlannerPreview"]?.observed == repetitions)
        #expect(grid.metrics["inputToReplySubmission"]?.observed == repetitions)
        #expect(grid.metrics["inputToActionDispatch"]?.observed == 0)
        #expect(grid.metrics["inputToLocalEffectReceipt"]?.observed == 0)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = String(decoding: try encoder.encode(grid), as: UTF8.self)
        #expect(!payload.contains(question) && !payload.contains(word))
        if benchmark { print("R11-SYNTHETIC-LATENCY " + payload) }
        await coordinator.clearLatencyDiagnostics()
        #expect(await coordinator.latencyDiagnostics() == nil)
        await coordinator.stop()
    }
}
