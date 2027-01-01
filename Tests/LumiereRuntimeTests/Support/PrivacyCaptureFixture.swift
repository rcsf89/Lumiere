import Foundation
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereTestSupport
@testable import LumiereRuntime

/// Exercise the real observer, speech coordinator, and speculative router with both possible
/// orderings of the initial foreground query and the synthetic capture. The old fixture raced
/// these reads and waited forever for a generation the privacy policy can correctly refuse.
enum PrivacyCaptureOrder: Sendable { case foregroundReadFirst, captureFirst }

struct PrivacyCaptureResult: Sendable {
    let captureReachedVault: Bool
    let routedWithExpectedContext: Bool
    let starts: Int
    let sentPrivateFrame: Bool
    let sentAnyImage: Bool
}

/// Cancellation-aware one-shot test milestone. It never advances an observer's
/// clock and never relies on the scheduling interval between two polls.
private final class PrivacyMilestone: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Bool?
    private var waiters: [UUID: AsyncStream<Bool>.Continuation] = [:]

    func finish(_ value: Bool = true) {
        let listeners: [AsyncStream<Bool>.Continuation] = lock.withLock {
            guard result == nil else { return [] }
            result = value
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        for listener in listeners { listener.yield(value); listener.finish() }
    }

    func wait() async -> Bool {
        guard !Task.isCancelled else { return false }
        let id = UUID(), (values, sender) = AsyncStream<Bool>.makeStream()
        let completed: Bool? = lock.withLock {
            if let result { return result }
            waiters[id] = sender
            return nil
        }
        if let completed { sender.finish(); return completed && !Task.isCancelled }
        defer {
            _ = lock.withLock { waiters.removeValue(forKey: id) }
            sender.finish()
        }
        for await value in values { return value && !Task.isCancelled }
        return false
    }
}

private final class PrivacyReadOrder: @unchecked Sendable {
    let order: PrivacyCaptureOrder
    private let lock = NSLock()
    private var treeRead = false, frontRead = false, switched = false
    let mayCapture = PrivacyMilestone()
    let didCapture = PrivacyMilestone()
    let routedOnExpectedContext = PrivacyMilestone()
    init(_ order: PrivacyCaptureOrder) { self.order = order }

    func sawTree() {
        let ready = lock.withLock { treeRead = true; return order == .captureFirst || frontRead }
        if ready { mayCapture.finish() }
    }
    func sawFront() {
        let ready = lock.withLock { frontRead = true; return treeRead }
        if ready { mayCapture.finish() }
    }
    func sawCapture() {
        lock.withLock { switched = true }
        didCapture.finish()
    }
    var captured: Bool { lock.withLock { switched } }
    func completedRoute(sensitive: Bool) {
        // Only the FIRST screen-backed routing can satisfy this milestone.
        // A wrong classification is a failure, even if a later read corrects it.
        routedOnExpectedContext.finish(sensitive == (order == .captureFirst))
    }
    func cancel() {
        mayCapture.finish(false)
        didCapture.finish(false)
        routedOnExpectedContext.finish(false)
    }
}

private struct PrivacyOrderedReader: AccessibilityReader {
    let base: FakeAccessibilityReader
    let ordering: PrivacyReadOrder
    func frontmostApplication() async throws -> AppRef? { try await base.frontmostApplication() }
    func frontmostResolution() async throws -> FrontmostResolution {
        if ordering.order == .captureFirst, !(await ordering.didCapture.wait()) {
            throw CancellationError()
        }
        let result = try await base.frontmostResolution()
        ordering.sawFront()
        return result
    }
    func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
        let result = try await base.snapshot(query)
        ordering.sawTree()
        return result
    }
    func element(at point: Point) async throws -> ScreenElement? { try await base.element(at: point) }
    func perform(_ action: String, on element: ElementID) async throws { try await base.perform(action, on: element) }
    func setValue(_ value: String, on element: ElementID) async throws { try await base.setValue(value, on: element) }
    func focus(_ element: ElementID) async throws { try await base.focus(element) }
    func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { base.changes(for: app) }
}

private struct PrivacyOrderedSource: ScreenSource {
    let frame: ScreenFrame
    let changeForeground: @Sendable () async throws -> Void
    func capture(_ config: CaptureConfiguration) async throws -> ScreenFrame {
        try await changeForeground()
        return frame
    }
    func displays() async throws -> [DisplayInfo] { [] }
    func frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func setActivity(_ level: CaptureActivity) async {}
}

/// Record completion only AFTER the real router has accepted/refused a screen-backed draft.
/// The negative assertion cannot pass merely because a background operation has not run yet.
private struct PrivacyOrderedRouter: TurnRouter {
    let engine: TurnRouterEngine
    let ordering: PrivacyReadOrder
    func warmUp() async { await engine.warmUp() }
    func cancelSpeculation() async { await engine.cancelSpeculation() }
    func speculate(transcript: Transcript, context: RoutingContext) async -> PreparedRoute? {
        let prepared = await engine.speculate(transcript: transcript, context: context)
        if context.snapshot != nil { ordering.completedRoute(sensitive: TurnRouterEngine.showsSecrets(context)) }
        return prepared
    }
    func route(transcript: Transcript, context: RoutingContext) async throws -> TurnRoute {
        try await engine.route(transcript: transcript, context: context)
    }
}

func checkOrderedPrivacyCapture(
    _ order: PrivacyCaptureOrder, transcript: Transcript, generator: any GeneratorProvider,
    starts: @escaping @Sendable () -> Int, started: AsyncStream<Void>, images: @escaping @Sendable () -> [ImagePayload]
) async -> PrivacyCaptureResult {
    let browser = AppRef(bundleID: "com.apple.Safari", name: "Safari", pid: 10)
    let vault = AppRef(bundleID: "com.1password.1password", name: "1Password", pid: 11)
    let page = AccessibilitySnapshot(app: browser, windowTitle: "Agenda", elements: [
        ScreenElement(id: ElementID(rawValue: "e1"), role: .button, rawRole: "AXButton", label: "Organizar",
                      frame: Rect(x: 0, y: 0, width: 80, height: 30), app: browser),
    ], capturedAt: Date())
    let reader = FakeAccessibilityReader(snapshots: [page], frontmost: browser), ordering = PrivacyReadOrder(order)
    let picture = ImagePayload(data: Data("private-vault-test-only".utf8), mimeType: "image/png", pixelWidth: 10, pixelHeight: 10)
    let source = PrivacyOrderedSource(frame: ScreenFrame(id: 1, display: DisplayID(rawValue: 1), capturedAt: Date(),
        frameInPoints: Rect(x: 0, y: 0, width: 10, height: 10), scale: 1, image: picture)) {
        guard await ordering.mayCapture.wait() else { throw CancellationError() }
        try Task.checkCancellation()
        reader.setSnapshots([page], frontmost: vault)
        ordering.sawCapture()
    }
    let observer = ScreenObserver(accessibilityReader: PrivacyOrderedReader(base: reader, ordering: ordering),
        screenSource: source, configuration: .init(ownProcessID: 1), observationClock: SteppedObservationClock())
    // No model timings are under test here. Like the observer clock, use the
    // existing manual coordinator/model clock: a scheduling pause cannot expire
    // a production deadline in this test of observation identity and disclosure.
    let time = ManualTimeSource()
    var engine = TurnRouterEngine(generator: generator, plannerSpeculationEnabled: true)
    engine.textModelWaitClock = time.source
    let coordinator = SessionCoordinator(dependencies: .init(router: PrivacyOrderedRouter(engine: engine, ordering: ordering),
        gate: FakeStepGate(), executor: FakeStepExecutor(), observer: observer, voice: FakeVoiceIO(),
        overlay: LoopFakeOverlay(), journal: ActionJournal(), eventBus: EventBus()), timeSource: time.source)
    // A real router completion, not the mere arrival of a fake frame, is the
    // negative case's evidence. The positive case also requires the generator's
    // actual start signal. The sole wall-clock bound is the standard Runtime
    // test-suite watchdog, not a local timing expectation or production deadline.
    let processed = await withTaskGroup(of: Bool.self) { children in
        children.addTask {
            await coordinator.beginPanelSpeech(handsOverPartials: true)
            await coordinator.speculate(partial: transcript)
            guard await ordering.didCapture.wait(), await ordering.routedOnExpectedContext.wait() else { return false }
            if order == .foregroundReadFirst {
                for await _ in started { return !Task.isCancelled && starts() == 1 }
                return false
            }
            return !Task.isCancelled
        }
        children.addTask {
            do { try await Task.sleep(for: SignalWait.limit) } catch { return false }
            return false
        }
        let result = await children.next() ?? false
        children.cancelAll()
        if !result {
            // Release every fixture waiter before stopping the owner. This also
            // prevents a late fake read from becoming a passed negative assertion.
            ordering.cancel()
            await coordinator.stop()
        }
        return result
    }
    await coordinator.stop()
    let last = try? await reader.frontmostApplication()
    let allImages = images()
    return PrivacyCaptureResult(captureReachedVault: ordering.captured && last == vault, routedWithExpectedContext: processed,
        starts: starts(), sentPrivateFrame: allImages.contains(picture), sentAnyImage: !allImages.isEmpty)
}
