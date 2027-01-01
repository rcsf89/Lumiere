import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereProviders
@testable import LumiereRuntime

/// End-to-end portable pipeline, real observer/router/parser/coordinator, with
/// synthetic ports only. It never uses the OS screen, microphone, input, or network.
@Suite("R11 requested capture pipeline latency")
struct R11CaptureLatencyTests {
    private struct Reader: AccessibilityReader {
        let page: AccessibilitySnapshot
        func frontmostApplication() async throws -> AppRef? { page.app }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot { page }
        func element(at point: Point) async throws -> ScreenElement? { nil }
        func perform(_ actionName: String, on element: ElementID) async throws { throw CancellationError() }
        func setValue(_ value: String, on element: ElementID) async throws { throw CancellationError() }
        func focus(_ element: ElementID) async throws { throw CancellationError() }
        func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { AsyncStream { $0.finish() } }
    }

    private actor Source: ScreenSource {
        let frame: ScreenFrame
        private(set) var requests = 0
        init(frame: ScreenFrame) { self.frame = frame }
        func displays() async throws -> [DisplayInfo] { [] }
        func capture(_ config: CaptureConfiguration) async throws -> ScreenFrame {
            try Task.checkCancellation()
            requests += 1
            return frame
        }
        nonisolated func frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error> {
            AsyncThrowingStream { $0.finish() }
        }
        func setActivity(_ level: CaptureActivity) async {}
    }

    private final class Generator: GeneratorProvider, @unchecked Sendable {
        let id = ProviderID(rawValue: "synthetic-vision")
        let kind = ProviderKind.generator
        let displayName = "Synthetic vision"
        let capabilities: Set<Capability> = [.textInput, .imageInput, .textGeneration, .streamingOutput]
        private let lock = NSLock()
        private var counts = (calls: 0, images: 0)
        var received: (calls: Int, images: Int) { lock.withLock { counts } }

        func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
            var images = 0
            for message in request.messages {
                for part in message.content {
                    if case .image = part { images += 1 }
                }
            }
            lock.withLock { counts.calls += 1; counts.images += images }
            return AsyncThrowingStream { continuation in
                continuation.yield(.textDelta("answer \"O"))
                continuation.yield(.textDelta(" quadro está vazio."))
                continuation.yield(.textDelta("\"\n"))
                continuation.yield(.finished(GenerationUsage(model: "synthetic", total: .zero)))
                continuation.finish()
            }
        }
    }

    private func trial() async throws -> SessionLatencySnapshot {
        let app = AppRef(bundleID: "test.synthetic.board", name: "Synthetic board", pid: 800)
        let page = AccessibilitySnapshot(app: app, windowTitle: "Synthetic board", elements: [
            ScreenElement(id: ElementID(rawValue: "e1"), role: .button, rawRole: "AXButton",
                          label: "Synthetic label", frame: Rect(x: 0, y: 0, width: 10, height: 10), app: app)
        ], capturedAt: Date())
        let image = ImagePayload(mimeType: "image/png", pixelWidth: 10, pixelHeight: 10) {
            Issue.record("Synthetic latency must not encode screen data")
            return Data()
        }
        let source = Source(frame: ScreenFrame(id: 1, display: DisplayID(rawValue: 1), capturedAt: Date(),
            frameInPoints: Rect(x: 0, y: 0, width: 10, height: 10), scale: 1, image: image))
        let observer = ScreenObserver(accessibilityReader: Reader(page: page), screenSource: source,
            configuration: .init(ownProcessID: 1, pageScanQuery: nil),
            observationClock: SteppedObservationClock())
        let generator = Generator()
        var parserConfig = StreamingPlanParserConfiguration()
        parserConfig.waitsForProviderEnd = true // same strict terminal barrier as Windows
        var router = TurnRouterEngine(generator: generator, planParser: .init(configuration: parserConfig),
                                      plannerSpeculationEnabled: false)
        let policyClock = ManualTimeSource()
        router.textModelWaitClock = policyClock.source
        let voice = FakeVoiceIO(), executor = FakeStepExecutor(), overlay = LoopFakeOverlay()
        let c = SessionCoordinator(dependencies: .init(router: router, gate: FakeStepGate(),
            executor: executor, observer: observer, voice: voice, overlay: overlay,
            journal: ActionJournal(), eventBus: EventBus()),
            configuration: .init(silentMode: true, speakReplies: false), timeSource: policyClock.source)
        await c.beginLatencyDiagnostics(capacity: 1)
        var typed = LoopTestFixtures.transcript("Descreve o que está no ecrã.", locale: "pt-PT")
        typed.origin = .typed
        await c.runTurn(transcript: typed, objectiveAdmission: 1)
        let grid = await c.latencyDiagnostics()
        let answers = await overlay.answers
        let calls = generator.received
        let steps = await executor.executedSteps
        let spoken = await voice.spokenTexts
        await c.stop()
        await observer.stop()
        #expect(await source.requests == 1, "one fresh explicitly requested synthetic capture")
        #expect(calls.calls == 1 && calls.images == 1, "real router called synthetic provider with the fake picture")
        #expect(!image.isEncoded && steps.isEmpty && spoken.isEmpty)
        #expect(answers.contains { !$0.isComplete })
        #expect(answers.last?.isComplete == true && answers.last?.text.contains("quadro") == true)
        return try #require(grid)
    }

    @Test func syntheticRequestedCapturePipelineBenchmark() async throws {
        let benchmark = ProcessInfo.processInfo.environment["LUMIERE_QA_R11_CAPTURE_LATENCY"] == "1"
        let repetitions = benchmark ? 25 : 1
        var numbers: [String: [Double]] = [:]
        let expected: Set<SessionLatencyMetric> = [.inputToInitialRouterImage, .inputToRoute,
                                                   .inputToFirstPlannerPreview, .inputToReplySubmission]
        for _ in 0..<repetitions {
            // A fresh in-memory session ensures one actual capture request each time;
            // setup/retirement are excluded from the coordinator admission timings.
            let snapshot = try await trial()
            #expect(snapshot.retainedTurns == 1)
            for metric in SessionLatencyMetric.allCases {
                let item = try #require(snapshot.metrics[metric.rawValue])
                #expect(item.observed == (expected.contains(metric) ? 1 : 0))
                #expect(item.notObserved == (expected.contains(metric) ? 0 : 1))
                if let measured = item.p50Milliseconds {
                    numbers[metric.rawValue, default: []].append(measured)
                }
            }
            let ordered = try [.inputToInitialRouterImage, .inputToRoute, .inputToFirstPlannerPreview,
                               .inputToReplySubmission].map { (metric: SessionLatencyMetric) in
                try #require(snapshot.metrics[metric.rawValue]?.p50Milliseconds)
            }
            #expect(zip(ordered, ordered.dropFirst()).allSatisfy { $0.0 <= $0.1 })
        }
        // Each one-turn snapshot contributes at most one numeric duration per stage.
        var metrics: [String: SessionLatencyPercentiles] = [:]
        for metric in SessionLatencyMetric.allCases {
            let sorted = numbers[metric.rawValue, default: []].sorted()
            func rank(_ percent: Int) -> Double? {
                guard !sorted.isEmpty else { return nil }
                return sorted[(sorted.count * percent + 99) / 100 - 1]
            }
            metrics[metric.rawValue] = .init(observed: sorted.count, notObserved: repetitions - sorted.count,
                p50Milliseconds: rank(50), p95Milliseconds: rank(95))
        }
        let aggregate = SessionLatencySnapshot(retainedTurns: repetitions, capacity: repetitions, metrics: metrics)
        if benchmark {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print("R11-SYNTHETIC-CAPTURE-LATENCY " + String(decoding: try encoder.encode(aggregate), as: UTF8.self))
        }
    }
}
