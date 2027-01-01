import Foundation
import LumiereCore
import LumierePlatform

/// Conformers return only after reading back the exact foreground window.
/// A launch that cannot be confirmed throws effectUnconfirmed.
package protocol ForegroundVerifiedApplicationController: ApplicationController {
    func openAndVerify(application: String) async throws -> (app: AppRef, window: WindowCaptureIdentity)
}

/// Configuration controlling how `ActionExecutor` resolves targets and handles interruption.
public struct ActionExecutorConfiguration: Hashable, Sendable {
    /// Accessibility action preferred for a single left click when the target element supports it.
    public var preferredClickAction: String
    /// Window for detecting two Escape presses from the user.
    public var doubleEscapeWindow: Duration
    /// Whether any real user mouse move interrupts the running action.
    public var interruptOnMouseMove: Bool
    /// Whether any real user mouse click interrupts the running action.
    public var interruptOnMouseClick: Bool
    /// Whether any real user key press interrupts the running action.
    public var interruptOnKeyPress: Bool
    /// Chunk size used for cooperative cancellation during `wait` actions.
    public var waitSliceDuration: Duration

    public init(
        preferredClickAction: String = "AXPress",
        doubleEscapeWindow: Duration = .seconds(1),
        interruptOnMouseMove: Bool = true,
        interruptOnMouseClick: Bool = true,
        interruptOnKeyPress: Bool = true,
        waitSliceDuration: Duration = .milliseconds(25)
    ) {
        self.preferredClickAction = preferredClickAction
        self.doubleEscapeWindow = doubleEscapeWindow
        self.interruptOnMouseMove = interruptOnMouseMove
        self.interruptOnMouseClick = interruptOnMouseClick
        self.interruptOnKeyPress = interruptOnKeyPress
        self.waitSliceDuration = waitSliceDuration
    }
}

/// Terminal native-input status used only for local presentation. It is not
/// the application effect, and carries no key, button, text or count.
enum NativeInputReceiptStatus: Hashable, Sendable {
    case noEventsAccepted, effectUnconfirmed
}

/// Detailed result returned by `ActionExecutor.executeStep(_:)`.
public struct ActionExecutionResult: Hashable, Sendable {
    public var step: ActionStep
    public var outcome: ActionOutcome
    public var duration: Duration
    public var interruptSource: InterruptSource?
    public var previousValue: String?
    public var usedAccessibilityAction: String?
    /// The field the text was read back in, as it is now: the proof that the step did what was asked. Nil when the text
    /// was not seen there, or was not looked for.
    public var writtenField: ScreenElement?
    public var openedApplication: AppRef?
    /// Whether that application was already running; nil when unknown.
    public var openedApplicationWasRunning: Bool? = nil
    /// Whether the action's side effect had already been applied (including partial `typeText`).
    public var effectApplied: Bool
    /// Dispatch may already have changed the target; never retry it, but do not claim a verified effect.
    public fileprivate(set) var hasUncertainEffect = false
    /// The scoped selection was independently read and already true; no
    /// mutation was attempted. This is not an applied-effect receipt.
    public fileprivate(set) var goalAlreadySatisfied = false
    /// How the expected effect was observed, if it was. Dispatch alone
    /// is `.dispatchOnly`, never a verification (see `VerifiedOutcome`).
    public fileprivate(set) var verificationEvidence: VerificationEvidence = .none

    /// Verified-done assessment of this step: verified only on an
    /// observed effect, uncertain (never blindly retried) when dispatch
    /// may have acted without a receipt, failed when nothing applied.
    public var verifiedOutcome: VerifiedOutcomeAssessment {
        let terminal: StepTerminal = switch outcome {
        case .success: .success
        case .failed: .failed
        case .skipped: .skipped
        case .cancelled: .cancelled
        }
        let expectsEffect: Bool = if case .wait = step.action { false } else { true }
        return .classify(.init(
            terminal: terminal,
            effectApplied: effectApplied,
            hasUncertainEffect: hasUncertainEffect,
            goalAlreadySatisfied: goalAlreadySatisfied,
            evidence: writtenField != nil && verificationEvidence == .none
                ? .readback : verificationEvidence,
            refusedUntouched: wasRefusedUntouched,
            expectsEffect: expectsEffect
        ))
    }
    /// Exact local-folder proof, or a terminal failure. The HWND is in-memory
    /// only; no private location is in the receipt or the action journal.
    /// Only a twice-observed no-op on a typed Windows MenuItem: true open, false closed.
    /// No text, action permission or external handle is exported.
    public fileprivate(set) var menuExpansionAlreadySatisfied: Bool?
    /// Local terminal disposition, never a successful fullscreen receipt.
    public fileprivate(set) var localMenuNotice: LocalMenuNotice?
    fileprivate(set) var knownFolderReceipt: KnownFolderOpenResult?
    fileprivate(set) var nativeInputReceipt: NativeInputReceiptStatus?
    public var journalEffect: Bool? { hasUncertainEffect ? nil : effectApplied }
    /// Whether the step was refused because its target is no longer the element the safety check approved.
    /// Nothing was sent to the screen; the caller should observe again and decide again.
    public var targetChanged: Bool
    /// How the step reached the screen: the most intrusive of accessibility, keystrokes and the real mouse.
    /// Nil when it touched none of them (waiting, opening an application).
    public var inputLevel: InputLevel?
    /// The windows over a target that they hide whole, which had no other way to be pressed: empty otherwise.
    public var hiddenBehind: [Rect] = []
    /// Where the wheel turned, over an area checked to be there; nil for anything else.
    public var wheelPoint: Point?

    /// Refused before anything reached the screen: it is as it was, and nothing on it is waited for.
    public var wasRefusedUntouched: Bool {
        if case .failed = outcome { return targetChanged && !effectApplied }
        return false
    }

    /// True when cancellation arrived after the action's effect had already been applied.
    public var interruptedAfterApply: Bool {
        outcome == .cancelled && effectApplied
    }

    public init(
        step: ActionStep,
        outcome: ActionOutcome,
        duration: Duration,
        interruptSource: InterruptSource? = nil,
        previousValue: String? = nil,
        usedAccessibilityAction: String? = nil,
        openedApplication: AppRef? = nil,
        effectApplied: Bool? = nil,
        targetChanged: Bool = false,
        inputLevel: InputLevel? = nil,
        writtenField: ScreenElement? = nil
    ) {
        self.step = step
        self.outcome = outcome
        self.duration = duration
        self.interruptSource = interruptSource
        self.previousValue = previousValue
        self.usedAccessibilityAction = usedAccessibilityAction
        self.openedApplication = openedApplication
        self.effectApplied = effectApplied ?? (outcome == .success)
        self.targetChanged = targetChanged
        self.inputLevel = inputLevel
        self.writtenField = writtenField
    }
}

public extension ActionJournal {
    /// Records the result produced by `ActionExecutor.executeStep(_:)`.
    @discardableResult
    func record(_ result: ActionExecutionResult, recordedAt: Date = Date()) -> JournalEntry {
        record(
            step: result.step,
            outcome: result.outcome,
            duration: result.duration,
            recordedAt: recordedAt,
            interruptSource: result.interruptSource,
            previousValue: result.previousValue,
            effectApplied: result.journalEffect,
            inputLevel: result.inputLevel,
            openedApplication: result.openedApplication
        )
    }
}

private enum KnownFolderStepError: Error { case terminal }

private enum TargetResolutionError: Error {
    /// Another window is over the place, and there is no free one to use instead. `hidden`: the windows, when they hide
    /// all of the target, or leave only other controls of it in sight.
    case underWindow(ElementID, hidden: [Rect])
    case targetNotApproved(ElementID)
    /// The accessibility action failed in a way that is not a refusal, and a real click was not allowed in its
    /// place (see `ClickRoute`): nothing more was sent.
    case clickNotSent(ElementID, action: String, reason: String)
    case focusMoved(ElementID)
    /// A dispatched seek could not be confirmed on the approved progress bar.
    case seekUnconfirmed
    case elementDisabled(ElementID)
    case noFocusedElement
    case noApprovedApplication
    /// Text or a paste was asked for, but the approved field names no application.
    case noApplicationForField
    case secureFieldAtPoint
    case missingFrame(ElementID)
    case appNotInFront(String)
    case appLeftFront(String)
    case pressUnconfirmed(ElementID)
    /// An action other than a press, sent, without an answer that says whether it happened.
    case actionUnconfirmed(ElementID, action: String)
    /// An action that was never sent, because the check before it failed: a plain failure (C).
    case actionNotSent(ElementID, action: String)
    case controlCharacter
    /// The application never answered whether the field still has the focus (busy with earlier keys, or
    /// hung), so no key was sent after that check.
    case focusUnanswered(ElementID)
    /// The text was written, and right after it the field did not hold it (N3).
    case textNotKept(ElementID)
}

private extension ApprovedElementError {
    var elementID: ElementID {
        switch self {
        case let .vanished(id), let .changed(id, _), let .covered(id): id
        }
    }

    func naming(_ id: ElementID?) -> ApprovedElementError {
        guard let id else { return self }
        return switch self {
        case .vanished: .vanished(id)
        case let .changed(_, attribute): .changed(id, attribute: attribute)
        case .covered: .covered(id)
        }
    }
}

private struct StepExecutionMetadata: Sendable {
    var previousValue: String?
    var usedAccessibilityAction: String?
    var writtenField: ScreenElement?
    var openedApplication: AppRef?
    var openedApplicationWasRunning: Bool?
    var knownFolderReceipt: KnownFolderOpenResult?
    var nativeInputReceipt: NativeInputReceiptStatus?
    var effectApplied = false
    var hasUncertainEffect = false
    var goalAlreadySatisfied = false
    var verificationEvidence: VerificationEvidence = .none
    var selectionFallbackUnverified = false
    var menuExpansionAlreadySatisfied: Bool?
    var localMenuNotice: LocalMenuNotice?
    var targetChanged = false
    var inputLevel: InputLevel?
    var hiddenBehind: [Rect] = []
    var wheelPoint: Point?
}

private actor StepMetadataTracker {
    private var metadata = StepExecutionMetadata()

    func setPreviousValue(_ value: String?) {
        metadata.previousValue = value
    }

    func setWrittenField(_ field: ScreenElement?) {
        metadata.writtenField = field
        if field != nil { markEvidence(.readback) }
    }

    /// Records stronger effect evidence. Evidence only ever upgrades:
    /// a later generic dispatch must not erase an observed receipt.
    func markEvidence(_ evidence: VerificationEvidence) {
        let rank: [VerificationEvidence: Int] = [
            .none: 0, .dispatchOnly: 1, .screenChanged: 2,
            .readback: 3, .typedReceipt: 4, .alreadySatisfied: 4,
        ]
        if (rank[evidence] ?? 0) > (rank[metadata.verificationEvidence] ?? 0) {
            metadata.verificationEvidence = evidence
        }
    }

    func setUsedAccessibilityAction(_ name: String?) {
        metadata.usedAccessibilityAction = name
    }

    func setOpenedApplication(_ app: AppRef?, wasRunning: Bool?) {
        metadata.openedApplication = app
        metadata.openedApplicationWasRunning = wasRunning
    }

    func recordKnownFolder(_ receipt: KnownFolderOpenResult) {
        metadata.knownFolderReceipt = receipt
        switch receipt {
        case .alreadyOpen:
            markGoalAlreadySatisfied()
        case let .confirmed(application, _):
            metadata.openedApplication = application
            markEffectApplied()
            markEvidence(.typedReceipt)
        case .unconfirmed:
            markUncertainEffect()
        case .notSent, .unsupported:
            break
        }
    }

    func markEffectApplied() {
        if !metadata.goalAlreadySatisfied { metadata.effectApplied = true }
        // Accepted dispatch is not an observed effect.
        markEvidence(.dispatchOnly)
    }

    func requireUnverifiedSelectionFallback() {
        metadata.selectionFallbackUnverified = true
    }

    func markGoalAlreadySatisfied() {
        metadata.goalAlreadySatisfied = true
        metadata.effectApplied = false
        markEvidence(.alreadySatisfied)
    }

    func localMenuResult(_ result: LocalMenuNotice) {
        metadata.localMenuNotice = result
        if result == .effectUnverified { markUncertainEffect() }
    }

    func markMenuAlreadySatisfied(expanded: Bool) {
        markGoalAlreadySatisfied()
        metadata.menuExpansionAlreadySatisfied = expanded
    }

    func markUncertainInputReceipt() {
        metadata.nativeInputReceipt = .effectUnconfirmed
        markUncertainEffect()
    }

    func markNoNativeEventsAccepted() {
        metadata.nativeInputReceipt = .noEventsAccepted
    }

    func markUncertainEffect() {
        metadata.goalAlreadySatisfied = false
        metadata.effectApplied = true // conservative retry fence, not a completion receipt
        metadata.hasUncertainEffect = true
    }

    /// Only while nothing has been applied: after that, deciding the request again would repeat it.
    func markTargetChanged() {
        if !metadata.effectApplied { metadata.targetChanged = true }
    }

    func turnedWheel(at point: Point) {
        metadata.wheelPoint = point
    }

    func hidden(behind windows: [Rect]) {
        metadata.hiddenBehind = windows
    }

    /// Keeps the most intrusive level the step has used so far.
    func use(_ level: InputLevel) {
        if let current = metadata.inputLevel, current >= level { return }
        metadata.inputLevel = level
    }

    func snapshot() -> StepExecutionMetadata {
        metadata
    }
}

private actor ExecutorInterruptState {
    private struct ActiveStep {
        let monitor: ExecutionAdmissionLatch<Void>
        let cancel: @Sendable () -> Void
        var interruptSource: InterruptSource?
    }

    private var detector: ExecutionInterruptDetector
    private var detectorMonitor: ExecutionAdmissionLatch<Void>?
    private var activeSteps: [UUID: ActiveStep] = [:]
    private var handledInputEventCount = 0

    init(detector: ExecutionInterruptDetector) {
        self.detector = detector
    }

    func beginStep(id: UUID, monitor: ExecutionAdmissionLatch<Void>, cancel: @escaping @Sendable () -> Void) -> Bool {
        guard monitor.canRegister, !Task.isCancelled else { return false }
        if detectorMonitor !== monitor {
            detector.doubleEscapeTracker.reset()
            detectorMonitor = monitor
        }
        activeSteps[id] = ActiveStep(monitor: monitor, cancel: cancel, interruptSource: nil)
        return true
    }

    func endStep(id: UUID) -> InterruptSource? {
        activeSteps.removeValue(forKey: id)?.interruptSource
    }

    func resetDetector() {
        detector.doubleEscapeTracker.reset()
    }

    func snapshot() -> ActionExecutorInterruptionSnapshot {
        ActionExecutorInterruptionSnapshot(
            activeStepCount: activeSteps.count,
            handledInputEventCount: handledInputEventCount
        )
    }

    func handle(_ event: UserInputEvent, monitor: ExecutionAdmissionLatch<Void>, eventBus: EventBus?) async {
        // A retired monitor callback queued on this actor cannot affect the
        // successor's detector or steps. Preserve Esc×2 within one lifecycle.
        guard detectorMonitor === monitor, (try? monitor.requireOpen()) != nil else { return }
        handledInputEventCount += 1
        if case .escapePressed = event {
            guard let source = detector.consume(event) else { return }
            await triggerInterrupt(source, monitor: monitor, eventBus: eventBus)
            return
        }

        // Mouse and non-Escape keyboard activity only interrupts an active
        // step in this exact monitor generation.
        guard activeSteps.values.contains(where: { $0.monitor === monitor }),
              let source = detector.consume(event) else { return }
        await triggerInterrupt(source, monitor: monitor, eventBus: eventBus)
    }

    private func triggerInterrupt(_ source: InterruptSource, monitor: ExecutionAdmissionLatch<Void>, eventBus: EventBus?) async {
        guard (try? monitor.requireOpen()) != nil else { return }
        var didTrigger = false
        for id in Array(activeSteps.keys) {
            if let active = activeSteps[id], active.monitor === monitor, active.interruptSource == nil {
                activeSteps[id]?.interruptSource = source
                active.cancel()
                didTrigger = true
            }
        }
        if didTrigger, let eventBus {
            await eventBus.publish(.interrupted(source))
        }
    }
}

struct ActionExecutorInterruptionSnapshot: Sendable {
    let activeStepCount: Int
    let handledInputEventCount: Int
}

/// Owns the persistent user-activity listener and double-Escape detector for an `ActionExecutor`.
private final class InterruptSession: @unchecked Sendable {
    let state: ExecutorInterruptState
    private let lock = NSLock()
    private var monitorTask: Task<Void, Never>?
    private var monitorAdmission: ExecutionAdmissionLatch<Void>?
    private var pendingActivityStream: AsyncStream<UserInputEvent>?

    init(configuration: ActionExecutorConfiguration) {
        let detector = ExecutionInterruptDetector(
            doubleEscapeWindow: configuration.doubleEscapeWindow,
            interruptOnMouseMove: configuration.interruptOnMouseMove,
            interruptOnMouseClick: configuration.interruptOnMouseClick,
            interruptOnKeyPress: configuration.interruptOnKeyPress
        )
        self.state = ExecutorInterruptState(detector: detector)
    }

    deinit {
        stopMonitoring()
    }

    func prepareMonitoring(input: any InputDriver) -> ExecutionAdmissionLatch<Void> {
        lock.withLock {
            if let admission = monitorAdmission { return admission }
            // Subscribe synchronously and retain THIS generation now. A step
            // delayed before registration must never adopt the monitor that
            // a later session started after stopMonitoring.
            let admission = ExecutionAdmissionLatch<Void>()
            monitorAdmission = admission
            pendingActivityStream = input.userActivity
            return admission
        }
    }

    func startMonitoring(admission: ExecutionAdmissionLatch<Void>, eventBus: EventBus?) -> Bool {
        lock.withLock {
            guard monitorAdmission === admission else { return false }
            if monitorTask != nil { return true }
            guard let activityStream = pendingActivityStream else { return false }
            pendingActivityStream = nil
            let state = self.state
            monitorTask = Task {
                // A step has registered its cancellation before asking for
                // this monitor. Signal readiness only from the actual
                // monitor task, not when it has merely been enqueued.
                guard !Task.isCancelled, admission.open(()) else { admission.revoke(); return }
                for await event in activityStream {
                    if Task.isCancelled || (try? admission.requireOpen()) == nil { break }
                    await state.handle(event, monitor: admission, eventBus: eventBus)
                }
            }
            return true
        }
    }

    func stopMonitoring() {
        let retired = lock.withLock {
            // Revoke synchronously at the generation handoff, before
            // releasing the lock or constructing a successor.
            monitorAdmission?.revoke()
            let task = monitorTask
            monitorTask = nil
            monitorAdmission = nil
            pendingActivityStream = nil
            return task
        }
        retired?.cancel()
    }

    func snapshot() async -> ActionExecutorInterruptionSnapshot {
        await state.snapshot()
    }
}

/// Test-only checkpoints for deterministic scheduling of startup races.
enum ActionStartupCheckpoint: Sendable { case beforeInterruptRegistration, beforeDispatch }

/// Executes `ActionStep` values against `InputDriver`, `ApplicationController` and `AccessibilityReader`.
///
/// Safety policy checks are intentionally outside this type and composed in Phase 2 by the agent loop.
/// The caller passes the element that check approved; the executor never looks an element id up in a new
/// reading of the screen, because ids are only reading order and may name another control by then.
public struct ActionExecutor: Sendable {
    public let input: any InputDriver
    public let applications: any ApplicationController
    public let accessibility: any AccessibilityReader
    public let eventBus: EventBus?
    public let configuration: ActionExecutorConfiguration
    private let applicationResolver: (any FastPathApplicationResolving)?
    private let textInserter: (any TextInserter)?
    private let pointerGuide: (any PointerGuide)?
    private let clock: any Clock<Duration>
    private let pointerClock: any Clock<Duration>
    private let typingPacing: TypingPacing
    private let style: @Sendable () -> ActionStyle
    private let interruptSession: InterruptSession
    private let trail = PointerTrail()
    private let logSink: (any LogSink)?
    // Injected only by internal tests. Production has no artificial startup wait.
    var startupCheckpoint: (@Sendable (ActionStartupCheckpoint) async -> Void)? = nil

    /// - Parameters:
    ///   - textInserter: writes a whole text at the keyboard focus without keystrokes ("só colar o texto").
    ///     Without one, that mode types the text in a single burst instead.
    ///   - pointerGuide: the visible cursor shown going to a point before the real mouse clicks there, in
    ///     foreground mode. Without one nothing is drawn.
    ///   - clock: paces the typing, the drag and the waits for the target app to come to the front.
    ///   - pointerClock: times the short wait a real click gives the visible cursor (`pointerArrivalCap`).
    ///   - typingPacing: how text is typed: blocks with no wait by default, see `TypingPacing`.
    ///   - style: the person's "Como escrever" and "Onde agir" choices; read once at the start of every step.
    ///   - logSink: where a drag given up halfway is noted ("drag cancelled"). Without one nothing is logged.
    public init(
        input: any InputDriver,
        applications: any ApplicationController,
        accessibility: any AccessibilityReader,
        eventBus: EventBus? = nil,
        configuration: ActionExecutorConfiguration = ActionExecutorConfiguration(),
        applicationResolver: (any FastPathApplicationResolving)? = nil,
        textInserter: (any TextInserter)? = nil,
        pointerGuide: (any PointerGuide)? = nil,
        clock: any Clock<Duration> = ContinuousClock(),
        pointerClock: any Clock<Duration> = ContinuousClock(),
        typingPacing: TypingPacing = TypingPacing(),
        style: @escaping @Sendable () -> ActionStyle = { ActionStyle.load() },
        logSink: (any LogSink)? = nil
    ) {
        self.input = input
        self.applications = applications
        self.accessibility = accessibility
        self.eventBus = eventBus
        self.configuration = configuration
        self.applicationResolver = applicationResolver
        self.textInserter = textInserter
        self.pointerGuide = pointerGuide
        self.clock = clock
        self.pointerClock = pointerClock
        self.typingPacing = typingPacing
        self.style = style
        self.logSink = logSink
        self.interruptSession = InterruptSession(configuration: configuration)
    }

    /// Clears any remembered Escape press on this executor's interrupt detector.
    public func resetInterruptState() async {
        await interruptSession.state.resetDetector()
    }

    /// Stops the persistent `userActivity` monitor owned by this executor.
    public func stopMonitoring() {
        interruptSession.stopMonitoring()
    }

    func interruptionSnapshot() async -> ActionExecutorInterruptionSnapshot {
        await interruptSession.snapshot()
    }

    /// Executes one step and returns only its terminal `ActionOutcome`.
    public func execute(_ step: ActionStep, approvedTarget: ScreenElement? = nil) async -> ActionOutcome {
        await executeStep(step, approvedTarget: approvedTarget).outcome
    }

    /// Executes one step, publishing lifecycle events and returning timing and undo metadata.
    ///
    /// - Parameter approvedTarget: the element the safety check evaluated for this step: the referenced
    ///   element, or the focused one for actions that go to the keyboard focus. A step that references an
    ///   element, or sends keystrokes, fails without it. Before acting, the live element must still match it.
    ///   For an action at a point it is the element the safety check found there, which must still be what a
    ///   click at that point reaches.
    public func executeStep(
        _ step: ActionStep,
        approvedTarget: ScreenElement? = nil
    ) async -> ActionExecutionResult {
        await executeStep(step, approvedTarget: approvedTarget, approvedDropTarget: nil, approvedApplication: nil)
    }

    /// - Parameters:
    ///   - approvedDropTarget: for a drag, the element the safety check found at the destination.
    ///   - approvedApplication: the application in front when the step was checked, the only one a shortcut
    ///     may go to. Without it, the application of `approvedTarget` is used.
    public func executeStep(
        _ step: ActionStep,
        approvedTarget: ScreenElement?,
        approvedDropTarget: ScreenElement?,
        approvedApplication: AppRef?
    ) async -> ActionExecutionResult {
        await executeStep(
            step, approvedTarget: approvedTarget, approvedDropTarget: approvedDropTarget,
            approvedApplication: approvedApplication, openURLWith: nil
        )
    }

    /// The same, and for `open-url` the application to open the URL with (the browser the request itself
    /// just opened, direct writing). Nil opens the URL in its default handler, as before.
    public func executeStep(
        _ step: ActionStep,
        approvedTarget: ScreenElement?,
        approvedDropTarget: ScreenElement?,
        approvedApplication: AppRef?,
        openURLWith: AppRef?
    ) async -> ActionExecutionResult {
        await executeStep(
            step, approvedTarget: approvedTarget, approvedDropTarget: approvedDropTarget,
            approvedApplication: approvedApplication, openURLWith: openURLWith, scrollPoint: nil
        )
    }

    public func pointerSurroundings() async -> PointerSurroundings {
        await input.pointerSurroundings()
    }

    /// The same, and for a scroll without a target the point the wheel goes to (`ScrollAreaChooser`):
    /// `approvedTarget` is then the area to scroll, which needs no keyboard focus.
    public func executeStep(
        _ step: ActionStep,
        approvedTarget: ScreenElement?,
        approvedDropTarget: ScreenElement?,
        approvedApplication: AppRef?,
        openURLWith: AppRef?,
        scrollPoint: Point?
    ) async -> ActionExecutionResult {
        await run(
            step, approvedTarget: approvedTarget, approvedDropTarget: approvedDropTarget,
            approvedApplication: approvedApplication, openURLWith: openURLWith, scrollPoint: scrollPoint, isLast: false
        )
    }

    public func executeLastStep(
        _ step: ActionStep,
        approvedTarget: ScreenElement?,
        approvedDropTarget: ScreenElement?,
        approvedApplication: AppRef?,
        openURLWith: AppRef?,
        scrollPoint: Point?
    ) async -> ActionExecutionResult {
        await run(
            step, approvedTarget: approvedTarget, approvedDropTarget: approvedDropTarget,
            approvedApplication: approvedApplication, openURLWith: openURLWith, scrollPoint: scrollPoint, isLast: true
        )
    }

    public func pointerGone() async { await trail.end() }

    public var glidesScrolls: Bool { true }

    public func glide(dx: Double, dy: Double, at point: Point, in app: AppRef, checksWindow: Bool) async -> Bool {
        if checksWindow, await accessibility.windowInFront(of: app, at: point) == nil { return false }
        guard !Task.isCancelled else { return false }
        return (try? await input.execute(.scroll(at: point, dx: dx, dy: dy))) != nil
    }

    public func wheelReaches(_ area: ScreenElement, at point: Point) async -> Bool {
        (try? await accessibility.pin(area, at: point)) != nil
    }

    private func run(
        _ step: ActionStep,
        approvedTarget: ScreenElement?,
        approvedDropTarget: ScreenElement?,
        approvedApplication: AppRef?,
        openURLWith: AppRef?,
        scrollPoint: Point?,
        isLast: Bool
    ) async -> ActionExecutionResult {
        await trail.end()
        let clock = ContinuousClock()
        let start = clock.now

        if let eventBus {
            await eventBus.publish(.stepProposed(step.withoutLocalMenuPurpose))
        }

        if Task.isCancelled {
            return await finish(
                step: step,
                outcome: .cancelled,
                start: start,
                clock: clock,
                interruptSource: nil,
                metadata: StepExecutionMetadata()
            )
        }

        do {
            try step.action.validate()
        } catch {
            return await finish(
                step: step,
                outcome: .failed(reason: Self.describe(error)),
                start: start,
                clock: clock,
                interruptSource: nil,
                metadata: StepExecutionMetadata()
            )
        }

        let monitor = interruptSession.prepareMonitoring(input: input)

        let style = self.style()
        let stepID = UUID()
        let tracker = StepMetadataTracker()
        let pointer = StepPointer()
        let startAdmission = ExecutionAdmissionLatch<ExecutionAdmissionLatch<Void>>()
        let executionTask = Task<Void, Error> {
            // An unstructured Task may start immediately. It has no authority
            // to perform even a local operation until cancellation is
            // installed and its own monitor generation has become ready.
            let monitor = try await startAdmission.wait()
            try monitor.requireOpen()
            try Task.checkCancellation()
            if let purpose = step.localVisibleMenuPurpose {
                // A sealed local semantic step cannot enter the generic focus,
                // AXPress or seek/retry paths, including on an invalid proof.
                try await self.performVisibleFullscreen(step, purpose: purpose, approved: approvedTarget, tracker: tracker)
                return
            }
            do {
                do {
                    try await self.performAction(
                        step.action,
                        scrollPoint: scrollPoint,
                        approvedTarget: approvedTarget,
                        approvedDropTarget: approvedDropTarget,
                        approvedApplication: approvedApplication,
                        openURLWith: openURLWith,
                        replacingAllowed: step.userAskedToReplaceText,
                        replacesFieldText: step.replacesFieldText,
                        readsBackText: step.rationale != ActionStep.directWriteRationale,
                        locallyAskedSystemFolder: step.origin == .fastPath ? step.locallyAskedSystemFolder : nil,
                        style: style,
                        tracker: tracker,
                        pointer: pointer
                    )
                    try await self.confirmSeek(step, approved: approvedTarget) {
                        try await self.performAction(
                            step.action, scrollPoint: scrollPoint, approvedTarget: approvedTarget,
                            approvedDropTarget: approvedDropTarget, approvedApplication: approvedApplication,
                            openURLWith: openURLWith, replacingAllowed: false, style: style, tracker: tracker,
                            pointer: pointer
                        )
                    }
                } catch where Self.isCover(error) {
                    // The place on the progress bar cannot be clicked: the bar's own steps take the media there.
                    guard let goal = ScreenIntentResolver.barGoal(of: step.rationale), let bar = approvedTarget,
                          bar.role == .slider,
                          try await self.moveMedia(by: bar, to: goal, context: StepContext(
                              style: style, approvedTarget: bar, approvedDropTarget: nil, tracker: tracker, pointer: pointer
                          )) else { throw error }
                }
            } catch let error as ApprovedElementError {
                await tracker.markTargetChanged()
                // A second check names the element by its private id; report the approved one instead.
                throw error.elementID == approvedDropTarget?.id ? error : error.naming(approvedTarget?.id)
            } catch LumiereError.elementNotFound(let id) {
                // Reported by the live handle, so under its private id; name the approved one instead.
                await tracker.markTargetChanged()
                throw ApprovedElementError.vanished(approvedTarget?.id ?? id)
            } catch TargetResolutionError.focusMoved(let id) {
                await tracker.markTargetChanged()
                throw TargetResolutionError.focusMoved(approvedTarget?.id ?? id)
            } catch TargetResolutionError.focusUnanswered(let id) {
                // Read under the live handle's private id; name the approved field instead.
                throw TargetResolutionError.focusUnanswered(approvedTarget?.id ?? id)
            } catch TargetResolutionError.textNotKept(let id) {
                // Read under the live handle's private id; name the approved field instead.
                throw TargetResolutionError.textNotKept(approvedTarget?.id ?? id)
            } catch let error as TargetResolutionError {
                if case .appLeftFront = error { await tracker.markTargetChanged() }
                if case let .underWindow(id, hidden) = error {
                    await tracker.markTargetChanged()
                    await tracker.hidden(behind: hidden)
                    throw TargetResolutionError.underWindow(approvedTarget?.id ?? id, hidden: hidden)
                }
                throw error
            }
        }

        var outcome: ActionOutcome
        var lostApprovedScope = false
        do {
            defer { startAdmission.revoke(); executionTask.cancel() }
            try await withTaskCancellationHandler {
                if let startupCheckpoint { await startupCheckpoint(.beforeInterruptRegistration) }
                try Task.checkCancellation()
                let registered = await interruptSession.state.beginStep(id: stepID, monitor: monitor) {
                    startAdmission.revoke()
                    executionTask.cancel()
                }
                guard registered else { throw CancellationError() }
                guard interruptSession.startMonitoring(admission: monitor, eventBus: eventBus) else { throw CancellationError() }
                try await monitor.wait()
                if let startupCheckpoint { await startupCheckpoint(.beforeDispatch) }
                try Task.checkCancellation()
                try monitor.requireOpen()
                guard startAdmission.open(monitor) else { throw CancellationError() }
                try await executionTask.value
            } onCancel: {
                startAdmission.revoke()
                executionTask.cancel()
            }
            outcome = Task.isCancelled ? .cancelled : .success
        } catch is CancellationError {
            outcome = .cancelled
        } catch LumiereError.cancelled {
            outcome = .cancelled
        } catch KnownFolderStepError.terminal {
            lostApprovedScope = true
            let receipt = await tracker.snapshot().knownFolderReceipt
            let reason = switch receipt {
            case .unconfirmed: "The requested folder location could not be verified after dispatch; no retry"
            case .unsupported: "The requested virtual folder has no verified filesystem route; no action sent"
            default: "The requested folder could not be verified or was not an explicit local request; no action sent"
            }
            outcome = Task.isCancelled ? .cancelled : .failed(reason: reason)
        } catch InputDispatchUncertainty.effectUnconfirmed {
            // A native batch was partly accepted or a later batch failed
            // after earlier dispatch. No inferred suffix, alternate route or
            // replan can safely complete the requested operation.
            await tracker.markUncertainInputReceipt()
            lostApprovedScope = true
            outcome = Task.isCancelled ? .cancelled : .failed(reason: "Native input may have been partly applied; stopped without retry")
        } catch TextInsertionError.effectUnconfirmed {
            // Submission began; the absence of an acknowledgement is not proof of no effect.
            await tracker.markUncertainInputReceipt()
            lostApprovedScope = true
            outcome = .failed(reason: "Text input may have been partly applied; stopped without retry")
        } catch TextInsertionError.inputRefused {
            // No text was dispatched by this operation. Preserve any earlier effect in the same step.
            lostApprovedScope = true
            let hadEffect = await tracker.snapshot().effectApplied
            if hadEffect { await tracker.markUncertainInputReceipt() }
            outcome = .failed(reason: hadEffect
                ? "Text input may have been partly applied; stopped without retry"
                : "Windows refused the text input; stopped without retry")
        } catch let refusal as InputDispatchRefusal {
            lostApprovedScope = true
            let hadEffect = await tracker.snapshot().effectApplied
            if hadEffect {
                // A clean later refusal cannot undo an earlier dispatch in
                // this same requested step. The total effect is uncertain.
                await tracker.markUncertainInputReceipt()
            } else if refusal == .noEventsAccepted {
                await tracker.markNoNativeEventsAccepted()
            }
            let reason: String
            if hadEffect {
                reason = "An earlier input may have been applied; stopped without retry"
            } else {
                switch refusal {
                case .hostUnavailable: reason = "Native UI refused input; no retry is permitted"
                case .windowChanged: reason = "Approved native window changed; no retry is permitted"
                case .unverifiedUndo: reason = UnverifiedUndoPolicy.refusalMessage
                case .noEventsAccepted: reason = "No native input events were accepted; no retry is permitted"
                }
            }
            outcome = .failed(reason: reason)
        } catch let error as TargetResolutionError {
            // Moving onto a different approved field/application is not a stale tree snapshot:
            // a new action requires a new request. No assumption about who moved the focus.
            switch error {
            case .focusMoved, .appLeftFront: lostApprovedScope = true
            case .actionNotSent:
                // The exact approved control or its operation could not be established.
                if ActionWindowContext.current != nil { lostApprovedScope = true }
            case .pressUnconfirmed, .actionUnconfirmed:
                // A window-bound dispatch may already have changed the UI. Stop this turn even
                // if the replacement control has a new UIA ID, no name, or the same geometry.
                if ActionWindowContext.current != nil {
                    lostApprovedScope = true
                    await tracker.markUncertainEffect()
                }
            case .seekUnconfirmed where ActionWindowContext.current != nil:
                lostApprovedScope = true
                if await tracker.snapshot().effectApplied { await tracker.markUncertainEffect() }
            default: break
            }
            outcome = Task.isCancelled ? .cancelled : .failed(reason: Self.describe(error))
        } catch {
            outcome = Task.isCancelled ? .cancelled : .failed(reason: Self.describe(error))
        }

        // The action went out without waiting for the drawn cursor; the cursor still ends its trip, so the
        // person sees it reach the target. A step that did not succeed cuts it short, and so does an interruption.
        if outcome != .success { pointer.cancel() }
        if isLast, outcome == .success {
            // Nothing waits for the drawing here: the same trip ends behind, and whoever checks a step next waits for it.
            trail.follow(pointer, guide: pointerGuide)
        } else {
            await withTaskCancellationHandler {
                await pointer.settle()
            } onCancel: {
                pointer.cancel()
            }
            // Whatever happened, the cursor drawing goes away before the next safety check looks at the screen.
            await pointerGuide?.finish()
        }

        let observedInterrupt = await interruptSession.state.endStep(id: stepID)
        if observedInterrupt != nil { outcome = .cancelled }
        // Keep the specific failed outcome and any partial effect in the journal. A real user interrupt
        // takes precedence, but both it and this typed safety signal are terminal for the coordinator.
        let interruptSource: InterruptSource? = observedInterrupt ?? (lostApprovedScope ? .safety : nil)

        let metadata = await tracker.snapshot()
        return await finish(
            step: step,
            outcome: outcome,
            start: start,
            clock: clock,
            interruptSource: interruptSource,
            metadata: metadata
        )
    }

    private func finish(
        step: ActionStep,
        outcome: ActionOutcome,
        start: ContinuousClock.Instant,
        clock: ContinuousClock,
        interruptSource: InterruptSource?,
        metadata: StepExecutionMetadata
    ) async -> ActionExecutionResult {
        let duration = start.duration(to: clock.now)
        let reportedStep = step.withoutLocalMenuPurpose
        if let eventBus {
            await eventBus.publish(.stepFinished(reportedStep, outcome))
        }
        var result = ActionExecutionResult(
            step: reportedStep,
            outcome: outcome,
            duration: duration,
            interruptSource: interruptSource,
            previousValue: metadata.previousValue,
            usedAccessibilityAction: metadata.usedAccessibilityAction,
            openedApplication: metadata.openedApplication,
            effectApplied: metadata.effectApplied,
            targetChanged: metadata.targetChanged,
            inputLevel: metadata.inputLevel,
            writtenField: outcome == .success ? metadata.writtenField : nil
        )
        result.hasUncertainEffect = metadata.hasUncertainEffect
        result.verificationEvidence = metadata.verificationEvidence
        result.knownFolderReceipt = metadata.knownFolderReceipt
        result.localMenuNotice = metadata.localMenuNotice
        result.nativeInputReceipt = metadata.nativeInputReceipt
        result.goalAlreadySatisfied = outcome == .success && metadata.goalAlreadySatisfied
        if result.goalAlreadySatisfied {
            result.menuExpansionAlreadySatisfied = metadata.menuExpansionAlreadySatisfied
            result.usedAccessibilityAction = nil
            result.inputLevel = nil
        }
        result.hiddenBehind = metadata.hiddenBehind
        result.wheelPoint = metadata.wheelPoint
        result.openedApplicationWasRunning = metadata.openedApplicationWasRunning
        return result
    }

    /// What one step needs while it runs: the person's choices and the element the safety check approved.
    private struct StepContext: Sendable {
        let style: ActionStyle
        let approvedTarget: ScreenElement?
        let approvedDropTarget: ScreenElement?
        let tracker: StepMetadataTracker
        let pointer: StepPointer
    }

    /// The longest a real click waits for the drawn cursor to reach its point (CUA idea, our design). The
    /// accessibility press does not wait at all: it needs no pointer.
    static let pointerArrivalCap = Duration.milliseconds(40)

    /// How long the target application gets to come to the front, and how often that is checked.
    private static let frontTimeout = Duration.milliseconds(750)
    private static let frontPoll = Duration.milliseconds(25)
    /// How many times, `frontPoll` apart, an application is asked whether it has moved the focus.
    private static let focusPolls = 10
    /// How many times in a row a read of the approved field may go unanswered before typing gives up, and the
    /// pause between two tries. An application still busy with the keys just sent (a long text, a fresh
    /// document) can miss the reader's short limit for a moment; about a second covers that without ever
    /// sending a key to a field whose focus was not confirmed.
    private static let unansweredFocusReads = 12
    private static let unansweredFocusPause = Duration.milliseconds(50)

    /// How often, and for how long, the window and the focus of an application just launched are looked for.
    static let windowPoll = Duration.milliseconds(50)
    static let windowChecks = 60
    private static let windowWait = Duration.seconds(3)

    /// An application just launched has no window for some hundreds of milliseconds, and typing then finds nothing
    /// with the keyboard. Waits until it is in front with a window and names a focused element, which need not be a
    /// text field (a calculator's display); never longer than `windowWait`. Both are asked of the application.
    private func awaitWindow(of app: AppRef) async throws {
        let started = ContinuousClock.now
        for _ in 0..<Self.windowChecks where ContinuousClock.now - started < Self.windowWait {
            if let front = try? await accessibility.frontmostApplication(), front.pid == app.pid,
               let tree = try? await accessibility.snapshot(AccessibilityQuery(
                   app: front, maxElements: 2, maxDepth: 0, interactiveOnly: false, includeOffscreen: false)),
               tree.elements.contains(where: { $0.rawRole == "AXWindow" }),
               (try? await accessibility.focusedElementNow(in: front)) != nil {
                return
            }
            try await clock.sleep(for: Self.windowPoll)
        }
    }

    /// The identity to open for `name`: the installed application the catalog knows by it, else the running
    /// application whose bundle identifier it is (a system app the catalog does not list is still there to be
    /// brought forward). Anything else is refused: a name is never handed to the system to guess.
    private func applicationIdentifier(for name: String) async throws -> String {
        guard let applicationResolver else { return name }
        if let resolved = applicationResolver.resolveExactApplication(named: name) { return resolved.bundleID }
        let running = try await applications.runningApplications()
        guard let bundleID = running.compactMap(\.bundleID).first(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
        else { throw LumiereError.invalidInput(ApplicationOpenFailure.unresolvedReason(name)) }
        return bundleID
    }

    /// A window-bound seek may poll the exact slider, never replay a dispatched click. A missing
    /// reading cannot prove success or authorize input at the same coordinate in a different window.
    private func confirmSeek(_ step: ActionStep, approved: ScreenElement?, again: () async throws -> Void) async throws {
        guard let target = ScreenIntentResolver.seekTarget(of: step.rationale),
              case let .click(.point(point), _, _) = step.action else { return }
        if let scope = ActionWindowContext.current {
            guard let approved, approved.role == .slider, approved.app?.pid == scope.identity.pid else {
                throw TargetResolutionError.seekUnconfirmed
            }
            for attempt in 0..<Self.seekReads {
                try Task.checkCancellation()
                let live: ScreenElement
                do { live = try await accessibility.pin(approved, at: point) }
                catch let refusal as InputDispatchRefusal { throw refusal }
                catch is CancellationError { throw CancellationError() }
                catch LumiereError.cancelled { throw LumiereError.cancelled }
                catch { throw TargetResolutionError.seekUnconfirmed }
                guard live.id == approved.id || (live.nativeID != nil && live.nativeID == approved.nativeID),
                      live.app?.pid == scope.identity.pid, live.role == .slider,
                      let now = ScreenIntentResolver.position(of: live) else { throw TargetResolutionError.seekUnconfirmed }
                if abs(Double(now) - Double(target)) <= Double(Self.seekTolerance) { return }
                if attempt + 1 < Self.seekReads { try await clock.sleep(for: Self.frontPoll) }
            }
            throw TargetResolutionError.seekUnconfirmed
        }
        // Unscoped platforms keep their own established seek behaviour.
        if try await barShows(target, at: point) { return }
        try await again()
        guard try await barShows(target, at: point) else { throw TargetResolutionError.seekUnconfirmed }
    }

    private func barShows(_ target: Int, at point: Point) async throws -> Bool {
        for _ in 0..<Self.seekReads {
            guard let bar = try? await accessibility.element(at: point), bar.role == .slider,
                  let now = ScreenIntentResolver.position(of: bar) else { return true }
            if abs(now - target) <= Self.seekTolerance { return true }
            try await clock.sleep(for: Self.frontPoll)
        }
        return false
    }

    private static let seekReads = 20
    private static let seekTolerance = 3

    private func performAction(
        _ action: Action,
        scrollPoint: Point?,
        approvedTarget: ScreenElement?,
        approvedDropTarget: ScreenElement?,
        approvedApplication: AppRef?,
        openURLWith: AppRef?,
        replacingAllowed: Bool,
        replacesFieldText: Bool = false,
        readsBackText: Bool = true,
        locallyAskedSystemFolder: KnownSystemFolder? = nil,
        style: ActionStyle,
        tracker: StepMetadataTracker,
        pointer: StepPointer
    ) async throws {
        try Task.checkCancellation()
        let context = StepContext(
            style: style,
            approvedTarget: approvedTarget,
            approvedDropTarget: approvedDropTarget,
            tracker: tracker,
            pointer: pointer
        )

        // Foreground mode acts in front of the screen so the person can see it. Background mode brings the
        // window forward only when keystrokes or the mouse leave no other way (see `bringTargetToFront`).
        let boundExpansion: Bool
        if case let .performElementAction(_, spelling) = action, accessibility is any WindowBoundMenuExpanding {
            boundExpansion = Self.boundMenuActionNames.contains(spelling.lowercased())
        } else { boundExpansion = false }
        if boundExpansion, case let .performElementAction(id, name) = action {
            guard let evidence = ActionWindowContext.current, evidence.rootElement != nil,
                  evidence.identity.token != 0, evidence.identity.pid > 0,
                  approvedTarget?.app?.pid == evidence.identity.pid, approvedTarget?.id == id,
                  approvedTarget?.role == .menuItem else { throw TargetResolutionError.actionNotSent(id, action: name) }
            try await requireFront(approvedTarget) // read-only; never activate a window to buy permission
        } else if style.visibility == .foreground, Self.actsOnTargetApplication(action) {
            try await bringTargetToFront(approvedTarget)
        }

        switch action {
        case let .click(target, button, count):
            let usedAction = try await performClick(target: target, button: button, count: count, context: context)
            await tracker.setUsedAccessibilityAction(usedAction)
            await tracker.markEffectApplied()

        case let .moveMouse(to):
            // Moving presses nothing, so what is under the pointer does not matter.
            try await bringTargetToFront(approvedTarget)
            await awaitPointer(at: to, pulse: false, context: context)
            try Task.checkCancellation()
            await tracker.use(.mouse)
            try await input.execute(.moveMouse(to: to))
            await tracker.markEffectApplied()

        case let .drag(from, to):
            try await performDrag(from: from, to: to, context: context)

        case let .scroll(.focused, dx, dy) where scrollPoint != nil && approvedTarget == nil && approvedApplication != nil:
            // The application did not answer in time: the wheel goes to its window, in front of all others by the
            // system's own list, and nothing is asked of it here either.
            guard var point = scrollPoint, let app = approvedApplication else { return }
            guard await isFrontmost(app) else { throw TargetResolutionError.appLeftFront(app.name) }
            if let cover = await accessibility.windowCover(overFrontWindowOf: app),
               let over = cover.windows.first(where: { $0.frame.contains(point) }) {
                logCover(by: "window", role: nil, app: over.app)
                guard Self.mayGoAround(cover, on: cover.home), let free = FreePart.places(
                    in: cover.home, under: cover.windows.map(\.frame), near: point).first
                else { throw TargetResolutionError.underWindow(ElementID(rawValue: "window"), hidden: []) }
                point = free
            }
            await awaitPointer(at: point, pulse: false, context: context)
            try Task.checkCancellation()
            guard await accessibility.windowInFront(of: app, at: point) != nil else {
                throw TargetResolutionError.appLeftFront(app.name)
            }
            await tracker.use(.mouse)
            try await input.execute(.scroll(at: point, dx: dx, dy: dy))
            await tracker.markEffectApplied()

        case let .scroll(target, dx, dy):
            let (point, element): (Point, ScreenElement?) = if target == .focused, let scrollPoint,
                let approvedTarget {
                // The mouse check right before the wheel still proves the point reaches this area.
                (scrollPoint, approvedTarget)
            } else {
                try await resolvePoint(for: target, approvedTarget: approvedTarget)
            }
            try Task.checkCancellation()
            try await mouse({ .scroll(at: $0, dx: dx, dy: dy) }, at: point, orElse: .anywhere, on: element, pulse: false,
                            context: context)
            await tracker.markEffectApplied()

        case let .typeText(text, target):
            var field = try await focusTarget(target ?? .focused, context: context)
            try Task.checkCancellation()
            let selects = replacesFieldText && !text.isEmpty && Self.holdsReplaceableText(field)
            if selects {
                guard !ControlCharacterPolicy.containsForbidden(text) else { throw TargetResolutionError.controlCharacter }
                field = try await selectAll(in: field, context: context)
            }
            let written = try await write(
                text, into: field, byKeys: selects, replaces: replacesFieldText, context: context)
            if readsBackText {
                await tracker.setWrittenField(
                    try await confirmWritten(text, into: written, before: field.value, typed: true))
            }

        case let .press(combo) where combo.targetsFrontApplication:
            guard let app = approvedApplication ?? approvedTarget?.app else {
                throw TargetResolutionError.noApprovedApplication
            }
            try await bringToFront(app)
            try Task.checkCancellation()
            await tracker.use(.keys)
            try await input.execute(.press(combo))
            await tracker.markEffectApplied()

        case let .press(combo):
            // The gate judged the control that has the focus: a key that acts on it goes to that one only.
            let acts = Self.actsOnFocus(combo)
            let focused = try await confirmFocus(approvedTarget, sameElement: acts, forKey: true)
            try Task.checkCancellation()
            // Keystrokes go to whichever application is in front, not to the one that owns the element.
            try await bringTargetToFront(approvedTarget)
            _ = try await awaitFocus(focused, sameElement: acts, forKey: true)
            // The wait for the focus can take long enough for another application to come forward.
            try await requireFront(approvedTarget)
            await tracker.use(.keys)
            try await input.execute(.press(combo))
            await tracker.markEffectApplied()

        case let .openApplication(name):
            if let folder = KnownSystemFolder(rawValue: name),
               let controller = applications as? any KnownFolderApplicationController {
                // A planner, replay or decoded origin flag cannot grant local
                // navigation. Only the exact final folder grammar supplied
                // the non-Codable marker. No app catalog or generic fallback.
                let receipt: KnownFolderOpenResult
                if folder == locallyAskedSystemFolder {
                    receipt = await controller.open(knownFolder: folder)
                } else {
                    receipt = .notSent
                }
                await tracker.recordKnownFolder(receipt)
                switch receipt {
                case .alreadyOpen, .confirmed: return
                case .notSent, .unsupported, .unconfirmed: throw KnownFolderStepError.terminal
                }
            }
            let identifier = try await applicationIdentifier(for: name)
            let running = try? await applications.runningApplications()
            let opened: AppRef
            if let controller = applications as? any ForegroundVerifiedApplicationController {
                let proof = try await controller.openAndVerify(application: identifier)
                guard VerificationEvidence.confirmedForeground(proof.app, window: proof.window) else {
                    throw InputDispatchUncertainty.effectUnconfirmed
                }
                opened = proof.app
                await tracker.markEvidence(.readback)
            } else {
                opened = try await applications.open(application: identifier)
            }
            let wasRunning = running?.contains {
                ($0.pid > 0 && $0.pid == opened.pid && $0.bundleID == opened.bundleID) || ($0.bundleID != nil && $0.bundleID == opened.bundleID)
            }
            await tracker.setOpenedApplication(opened, wasRunning: wasRunning)
            await tracker.markEffectApplied()
            if !(applications is any ForegroundVerifiedApplicationController), wasRunning == false {
                try await awaitWindow(of: opened)
            }

        case let .openURL(url):
            if let openURLWith {
                try await applications.open(url: url, with: openURLWith)
            } else {
                try await applications.open(url: url)
            }
            await tracker.markEffectApplied()

        case let .activate(app):
            try await applications.activate(app)
            await tracker.markEffectApplied()

        case let .performElementAction(elementID, name):
            let element = try await pinElement(elementID, approvedTarget: approvedTarget)
            try Task.checkCancellation()
            await tracker.use(.accessibility)
            do {
                try await performWithStateReceipt(name, on: element, tracker: tracker)
            } catch LumiereError.timeout {
                // R3: as for a click, the action may have happened: report it as applied, never repeat it.
                await tracker.setUsedAccessibilityAction(name)
                await tracker.markEffectApplied()
                throw name == configuration.preferredClickAction
                    ? TargetResolutionError.pressUnconfirmed(elementID)
                    : TargetResolutionError.actionUnconfirmed(elementID, action: name)
            } catch AccessibilityActionError.unconfirmed {
                // R4: sent, and answered with an error that does not prove the app refused it.
                await tracker.setUsedAccessibilityAction(name)
                await tracker.markEffectApplied()
                throw TargetResolutionError.actionUnconfirmed(elementID, action: name)
            } catch AccessibilityActionError.notSent {
                // C: the check before the action failed, so nothing was sent and nothing may have happened.
                throw TargetResolutionError.actionNotSent(elementID, action: name)
            }
            await tracker.setUsedAccessibilityAction(name)
            await tracker.markEffectApplied()

        case let .setValue(elementID, value):
            let element = try await pinElement(elementID, approvedTarget: approvedTarget)
            try Task.checkCancellation()
            let written: String
            switch ExistingTextProtection.decide(
                newValue: value, element: element, replacingAllowed: replacingAllowed
            ) {
            case .replace:
                written = value
            case let .append(whole):
                logSink?.log(.info, category: "ActionExecutor",
                             "set-value converted to append: kept existing text element=\(elementID.rawValue)")
                written = whole
            case .refuse:
                logSink?.log(.info, category: "ActionExecutor",
                             "set-value refused: existing text unreadable element=\(elementID.rawValue)")
                throw LumiereError.invalidInput(ExistingTextProtection.refusalReason)
            }
            await tracker.use(.accessibility)
            if let applied = try await performBoundWholeValue(written, into: element, tracker: tracker), applied {
                // No field content or baseline is retained for journal/undo.
                return
            }
            await tracker.setPreviousValue(element.value)
            do {
                try await accessibility.setValue(written, on: element.id)
            } catch AccessibilityActionError.unconfirmed where ActionWindowContext.current != nil {
                // UIA already entered SetValue; an unsuccessful return is not proof of no mutation.
                throw TextInsertionError.effectUnconfirmed
            } catch AccessibilityActionError.notSent where ActionWindowContext.current != nil {
                throw TextInsertionError.inputRefused
            }
            await tracker.markEffectApplied()
            if readsBackText,
               try await confirmWritten(written, into: element, before: element.value, typed: false) != nil {
                await tracker.markEvidence(.readback)
            }

        case let .wait(milliseconds):
            try await cooperativeWait(milliseconds: milliseconds)
        }

        try Task.checkCancellation()
    }

    /// Whether the action is carried out on the application the approved element belongs to.
    private static func actsOnTargetApplication(_ action: Action) -> Bool {
        switch action {
        case .openApplication, .openURL, .activate, .wait: false
        // A shortcut goes to the application that was in front, which brings itself forward if needed.
        case let .press(combo): !combo.targetsFrontApplication
        default: true
        }
    }

    // MARK: Front application and visible pointer

    private func isFrontmost(_ app: AppRef) async -> Bool {
        guard case let .external(front)? = try? await accessibility.frontmostResolution() else { return false }
        return front.pid == app.pid
    }

    /// Brings the application of the approved element to the front and waits until it is there.
    ///
    /// Keystrokes and mouse events always go to the application in front, whichever window the approved
    /// element sits in, so every path that uses them calls this first, in either mode. Foreground mode also
    /// calls it before accessibility actions, so the person sees the app being worked on.
    /// Does nothing when the element names no application or the application is already in front.
    /// If the application does not come forward in time, nothing is sent to the screen.
    private func bringTargetToFront(_ target: ScreenElement?) async throws {
        guard let app = target?.app else { return }
        try await bringToFront(app)
    }

    /// Fails unless the application of `target` is still the one in front, without bringing it back.
    ///
    /// The last check before every key: keystrokes go to whichever application is in front, and one that
    /// activates itself (a dialog, a call, an update) would get them. Bringing the approved one back could
    /// take the keys away from what the person is doing now, so the step stops instead.
    ///
    /// With no application known for the approved element there is nothing to compare the front with, so the
    /// keys are not sent. `bringTargetToFront`, which sends nothing, still lets it pass.
    private func requireFront(_ target: ScreenElement?) async throws {
        guard let app = target?.app else { throw TargetResolutionError.noApplicationForField }
        guard await isFrontmost(app) else { throw TargetResolutionError.appLeftFront(app.name) }
    }

    private func bringToFront(_ app: AppRef) async throws {
        if await isFrontmost(app) { return }
        try await applications.activate(app)
        let polls = max(1, Int(Self.frontTimeout / Self.frontPoll))
        for _ in 0..<polls {
            try Task.checkCancellation()
            try await clock.sleep(for: Self.frontPoll)
            if await isFrontmost(app) { return }
        }
        throw TargetResolutionError.appNotInFront(app.name)
    }

    /// Sends one mouse primitive after the front application is right and, in foreground mode, after the
    /// visible cursor has had up to `pointerArrivalCap` to reach `point`: the mouse never waits for the whole
    /// animation, which goes on while it acts.
    ///
    /// The real mouse acts on whatever is at the point, so the last thing done before it is to check that
    /// this is still `element`. Returns the live element, nil when none was approved.
    @discardableResult
    private func mouse(
        _ primitive: InputPrimitive,
        at point: Point,
        on element: ScreenElement?,
        pulse: Bool,
        textFocusOnly: Bool = false,
        context: StepContext
    ) async throws -> ScreenElement? {
        try await mouse({ _ in primitive }, at: point, orElse: .nowhere, on: element, pulse: pulse,
                        textFocusOnly: textFocusOnly, context: context)
    }

    /// Where else the mouse may act when another window is over the point.
    private enum Elsewhere {
        /// A place chosen by the person, by a picture or by what it means (a time on a bar) is that place or none.
        case nowhere
        /// Any part of the element does the same: its largest free one.
        case freePart
        /// Any place of the area turns the same wheel.
        case anywhere
    }

    @discardableResult
    private func mouse(
        _ primitive: (Point) -> InputPrimitive,
        at wanted: Point,
        orElse elsewhere: Elsewhere,
        on element: ScreenElement?,
        pulse: Bool,
        textFocusOnly: Bool = false,
        context: StepContext
    ) async throws -> ScreenElement? {
        var point = wanted
        try await bringTargetToFront(context.approvedTarget)
        await awaitPointer(at: point, pulse: pulse, context: context)
        try Task.checkCancellation()
        let live: ScreenElement?
        covered: do {
            live = try await confirmPoint(point, reaches: element)
        } catch ApprovedElementError.covered(let id) {
            guard let element else { throw ApprovedElementError.covered(id) }
            let pinned = try? await accessibility.pin(element)
            let cover = if let pinned { await accessibility.windowCover(over: pinned) } else { WindowCover?.none }
            let window = cover?.windows.first { $0.frame.contains(point) }
            let hit = window == nil ? try? await accessibility.element(at: point) : nil
            logCover(by: window == nil ? "element" : "window", role: hit?.rawRole, app: window == nil ? hit?.app : window?.app)
            if let cover, window != nil || elsewhere == .anywhere {
                let free = try await freePoint(of: pinned ?? element, instead: point, elsewhere, under: cover, id: id)
                await awaitPointer(at: free, pulse: pulse, context: context)
                try Task.checkCancellation()
                // The same check, at the new place: what it refuses there is refused.
                live = try await confirmPoint(free, reaches: element)
                point = free
                break covered
            }
            guard Self.revealsByHovering(primitive(point)) else { throw ApprovedElementError.covered(id) }
            // Only a passive surface of the same app that holds the control (the video under its own progress
            // bar) is worth a hover; a button, a field or a dialog in front means the target is really covered.
            guard let hit, Self.mayHideControls(hit, over: element) else { throw ApprovedElementError.covered(id) }
            // Players and toolbars hide their controls until the pointer is over them: the progress bar of a video
            // is in the tree, but the hit test reaches the video above it (field test of 21/12/2026, 15h25: the
            // seek failed twice as "covered"). The pointer goes there first, with no button down, and the same
            // check runs once more; still covered, nothing is clicked.
            try Task.checkCancellation()
            await context.tracker.use(.mouse)
            try await input.execute(.moveMouse(to: point))
            try await clock.sleep(for: Self.hoverRevealDelay)
            try Task.checkCancellation()
            do {
                live = try await confirmPoint(point, reaches: element)
            } catch ApprovedElementError.covered {
                throw ApprovedElementError.covered(id)
            }
        }
        // Typing may focus a field by clicking it, never activate another control as a side effect.
        // Check the pinned live target after the normal coverage checks and before dispatch.
        if textFocusOnly {
            guard let element, let live,
                  [ElementRole.textField, .textArea, .comboBox].contains(element.role),
                  [ElementRole.textField, .textArea, .comboBox].contains(live.role),
                  !ObservationValuePolicy.isSecureSingleElement(element),
                  !ObservationValuePolicy.isSecureSingleElement(live) else {
                throw TargetResolutionError.noFocusedElement
            }
        }
        try Task.checkCancellation()
        await context.tracker.use(.mouse)
        try await input.execute(primitive(point))
        if element != nil, case .scroll = primitive(point) { await context.tracker.turnedWheel(at: point) }
        return live
    }

    /// Another place of `element` for the mouse, out from under the windows over `point`. Throws when there is none, or
    /// when one of them asks for an answer: that one is dealt with first, by the person.
    private func freePoint(
        of element: ScreenElement, instead point: Point, _ elsewhere: Elsewhere, under cover: WindowCover, id: ElementID
    ) async throws -> Point {
        let windows = cover.windows.map(\.frame)
        guard let area = element.frame?.intersection(cover.home), Self.mayGoAround(cover, on: area) else {
            throw TargetResolutionError.underWindow(id, hidden: [])
        }
        switch elsewhere {
        case .nowhere:
            break
        case .freePart:
            if let free = FreePart.point(of: area, under: windows),
               !(await accessibility.isAnotherControl(at: free, inside: element)) { return free }
            throw TargetResolutionError.underWindow(id, hidden: windows.filter { $0.intersection(area) != nil })
        case .anywhere:
            for place in FreePart.places(in: area, under: windows, near: point) {
                try Task.checkCancellation()
                if (try? await accessibility.pin(element, at: place)) != nil { return place }
            }
        }
        guard windows.contains(where: { $0.contains(point) }) else { throw ApprovedElementError.covered(id) }
        throw TargetResolutionError.underWindow(id, hidden: [])
    }

    /// Whether what is over `area` only floats there. A permission or password dialog, a password manager and anything
    /// that waits for an answer stop the step, as before.
    static func mayGoAround(_ cover: WindowCover, on area: Rect) -> Bool {
        !cover.windows.contains { window in
            window.frame.intersection(area) != nil && (window.asksForAnAnswer
                || SurfaceClassifier.isSystemSecurityDialog(owner: window.app)
                || SurfaceClassifier.isPasswordManagerSurface(app: window.app))
        }
    }

    private static func isCover(_ error: any Error) -> Bool {
        if case .covered? = error as? ApprovedElementError { return true }
        if case .underWindow? = error as? TargetResolutionError { return true }
        return false
    }

    /// Who is over the place, never what it says.
    private func logCover(by what: String, role: String?, app: AppRef?) {
        logSink?.log(.info, category: "ActionExecutor",
                     "covered by=\(what) role=\(role ?? "-") app=\(app?.bundleID ?? app?.name ?? "-")")
    }

    // MARK: The media, by its bar

    private static let barRead = Duration.milliseconds(25)
    private static let barReads = 12

    /// Takes the media to `goal` seconds by the steps of its progress bar: the bar's own increment, or an arrow key with
    /// the focus on it. One step is sent, its size read, and the rest go together, never past what was asked. False with
    /// the media where it was: the bar does not say or does not move, or the way is too long for steps.
    private func moveMedia(by bar: ScreenElement, to goal: Int, context: StepContext) async throws -> Bool {
        if let scope = ActionWindowContext.current {
            return try await moveVerifiedMedia(by: bar, to: goal, scope: scope, context: context)
        }
        guard var live = try? await accessibility.pin(bar), let start = ScreenIntentResolver.position(of: live) else { return false }
        // Over the bar, what waits for an answer comes first, and a key could be meant for it.
        if let frame = live.frame, let cover = await accessibility.windowCover(over: live), !Self.mayGoAround(cover, on: frame) {
            return false
        }
        var now = start
        if abs(goal - now) > ProgressBarSteps.far {
            guard let place = await freePlace(on: live, near: goal, from: now) else { return false }
            try await mouse(.click(button: .left, at: place.point, count: 1), at: place.point, on: bar, pulse: true, context: context)
            await context.tracker.markEffectApplied()
            guard let read = try await position(of: bar, when: { abs($0 - place.second) <= place.slack }) else {
                throw TargetResolutionError.seekUnconfirmed
            }
            now = read
            live = try await accessibility.pin(bar)
        }
        if abs(goal - now) <= 1 { return true }
        let forward = goal > now
        let before = now
        do {
            try await step(live, of: bar, forward: forward, context: context)
        } catch InputDispatchUncertainty.effectUnconfirmed {
            throw InputDispatchUncertainty.effectUnconfirmed
        } catch TextInsertionError.effectUnconfirmed {
            throw TextInsertionError.effectUnconfirmed
        } catch let refusal as InputDispatchRefusal {
            throw refusal
        } catch let error where !(error is CancellationError) && !Task.isCancelled {
            // Not sent: the bar took neither.
            logSink?.log(.info, category: "ActionExecutor", "bar steps sent=no")
            if await context.tracker.snapshot().effectApplied { throw error }
            return false
        }
        guard let read = try await position(of: bar, when: { ProgressBarSteps.size(from: before, to: $0, forward: forward) != nil }),
              let size = ProgressBarSteps.size(from: before, to: read, forward: forward) else {
            logSink?.log(.info, category: "ActionExecutor", "bar steps moved=no")
            if await context.tracker.snapshot().effectApplied { throw TargetResolutionError.seekUnconfirmed }
            return false
        }
        switch ProgressBarSteps.next(at: read, goal: goal, step: size, forward: forward) {
        case .takeBack:
            try await step(live, of: bar, forward: !forward, context: context)
            logSink?.log(.info, category: "ActionExecutor", "bar steps size=\(size) taken back")
            // After the click on the bar this is as near as its steps go.
            return await context.tracker.snapshot().effectApplied
        case let .go(more):
            await context.tracker.markEffectApplied()
            for _ in 0..<more {
                try Task.checkCancellation()
                try await step(live, of: bar, forward: forward, context: context)
            }
            let end = read + (forward ? 1 : -1) * more * size
            guard try await position(of: bar, when: { forward ? $0 >= end - 1 : $0 <= end + 1 + more }) != nil else {
                throw TargetResolutionError.seekUnconfirmed
            }
            logSink?.log(.info, category: "ActionExecutor", "bar steps size=\(size) count=\(more + 1)")
            return true
        }
    }

    /// Window-bound media fallback: exactly one known native increment at a
    /// time, on the retained approved control. A positive/ambiguous dispatch
    /// is terminal unless the independent numeric read proves the next step.
    private func moveVerifiedMedia(by bar: ScreenElement, to goal: Int, scope: ActionWindowEvidence,
                                   context: StepContext) async throws -> Bool {
        let clockStart = ContinuousClock.now
        let budget = BoundMediaProgressPolicy.totalBudget
        let refusal = TargetResolutionError.actionNotSent(bar.id, action: "media seek")
        guard scope.rootElement != nil, bar.app?.pid == scope.identity.pid,
              bar.role == .slider, let frame = bar.frame,
              let reader = accessibility as? any WindowBoundMediaSliderReader,
              let low = bar.minValue, let high = bar.maxValue else { throw refusal }
        return try await withTypedReceiptAdmission(kind: .mediaSlider, element: bar, within: scope.identity) {
            if let cover = await accessibility.windowCover(over: bar), !Self.mayGoAround(cover, on: frame) { throw refusal }
            let openingBudget = min(BoundMediaProgressPolicy.stepBudget, budget - (ContinuousClock.now - clockStart))
            guard openingBudget > .zero else { throw refusal }
            let initial: BoundMediaSliderState?
            do { initial = try await reader.readBoundMediaSlider(bar, within: scope.identity, budget: openingBudget) }
            catch is CancellationError { throw CancellationError() }
            catch { throw refusal }
            guard var before = initial, before.sliderID == bar.id, before.window == scope.identity,
                  before.minimum == low, before.maximum == high,
                  let requested = BoundMediaProgressPolicy.rawGoal(goal, in: before),
                  !BoundMediaProgressPolicy.reached(before, goal: requested) else { throw refusal }
            // A textual media clock is in seconds, but UIA RangeValue has no
            // unit contract. Do not send a native increment in a contradictory
            // numeric domain (e.g. milliseconds). Compare the original approved
            // numeric position, not the fresh value after natural playback.
            // Unrecognizable text is not affirmative unit evidence; any
            // recognized disagreeing clock vetoes the scoped fallback.
            for text in [bar.valueDescription, bar.value, bar.label, bar.title].compactMap({ $0 }) {
                guard text.utf8.count <= 4_096 else { throw refusal }
                if let time = ScreenIntentResolver.timePair(text) {
                    guard let approvedValue = bar.value.flatMap(Double.init),
                          BoundMediaProgressPolicy.agreesWithClock(before, approvedValue: approvedValue,
                            current: time.current, total: time.total) else { throw refusal }
                }
            }
            var liveGeometry = bar
            liveGeometry.frame = before.frame
            guard ElementIdentity.mismatch(approved: bar, live: liveGeometry) == nil else { throw refusal }
            let forward = requested > before.value
            let action = forward ? "AXIncrement" : "AXDecrement"
            guard bar.actions.contains(action), BoundMediaProgressPolicy.reachable(before, goal: requested,
                forward: forward, limit: BoundMediaProgressPolicy.maximumSteps) else { throw refusal }

            for index in 0..<BoundMediaProgressPolicy.maximumSteps {
                // No crossing the raw goal, inferred clamp, keyboard fallback,
                // compensating inverse, or blind group of further increments.
                let stepStart = ContinuousClock.now
                let totalRemaining = budget - (stepStart - clockStart)
                guard totalRemaining > .zero, !Task.isCancelled,
                      BoundMediaProgressPolicy.reachable(before, goal: requested, forward: forward,
                        limit: BoundMediaProgressPolicy.maximumSteps - index),
                      let target = BoundMediaProgressPolicy.nextTarget(from: before, goal: requested, forward: forward) else {
                    if await context.tracker.snapshot().effectApplied { throw TargetResolutionError.seekUnconfirmed }
                    try Task.checkCancellation()
                    throw refusal
                }
                let stepBudget = min(totalRemaining, BoundMediaProgressPolicy.stepBudget)
                await context.tracker.use(.accessibility)
                do {
                    try await reader.stepBoundMediaSlider(bar, within: scope.identity, expected: before,
                        forward: forward, target: target, goal: requested, deadline: stepStart + stepBudget)
                } catch AccessibilityActionError.notSent {
                    if await context.tracker.snapshot().effectApplied { throw TargetResolutionError.seekUnconfirmed }
                    throw refusal
                } catch let error as InputDispatchRefusal {
                    throw error
                } catch is CancellationError {
                    if await context.tracker.snapshot().effectApplied { throw TargetResolutionError.seekUnconfirmed }
                    throw CancellationError()
                } catch {
                    // The native provider may already have accepted the step.
                    // Never send anything else while its effect is unknown.
                    await context.tracker.markEffectApplied()
                    throw TargetResolutionError.seekUnconfirmed
                }
                await context.tracker.markEffectApplied()
                var confirmed: BoundMediaSliderState?
                do {
                    for poll in 0..<Self.barReads {
                        if poll > 0 { try await clock.sleep(for: Self.barRead) }
                        try Task.checkCancellation()
                        let remaining = stepBudget - (ContinuousClock.now - stepStart)
                        guard remaining > .zero, let read = try await reader.readBoundMediaSlider(bar,
                            within: scope.identity, budget: remaining) else { throw TargetResolutionError.seekUnconfirmed }
                        try Task.checkCancellation()
                        let elapsed = ContinuousClock.now - stepStart
                        guard elapsed < stepBudget else { throw TargetResolutionError.seekUnconfirmed }
                        switch BoundMediaProgressPolicy.observe(before, read, target: target, forward: forward, elapsed: elapsed) {
                        case .waiting: continue
                        case .confirmed: confirmed = read
                        case .invalid: throw TargetResolutionError.seekUnconfirmed
                        }
                        if confirmed != nil { break }
                    }
                } catch {
                    throw TargetResolutionError.seekUnconfirmed
                }
                guard let observed = confirmed, !Task.isCancelled else { throw TargetResolutionError.seekUnconfirmed }
                if BoundMediaProgressPolicy.reached(observed, goal: requested) {
                    await context.tracker.markEvidence(.typedReceipt)
                    return true
                }
                before = observed
            }
            throw TargetResolutionError.seekUnconfirmed
        }
    }

    /// The place of the bar nearest to `goal` that no window covers, when it is nearer than where the media is.
    private func freePlace(on bar: ScreenElement, near goal: Int, from now: Int) async -> (point: Point, second: Int, slack: Int)? {
        guard let frame = bar.frame, frame.size.width > 2,
              let total = ScreenIntentResolver.timeShown(by: bar, in: [bar])?.total, total > 0,
              let cover = await accessibility.windowCover(over: bar), Self.mayGoAround(cover, on: frame),
              let point = FreePart.along(
                  frame, nearest: frame.minX + Double(goal) / Double(total) * frame.size.width, under: cover.windows.map(\.frame))
        else { return nil }
        let second = Int(((point.x - frame.minX) / frame.size.width * Double(total)).rounded())
        guard abs(goal - second) < abs(goal - now), abs(goal - second) <= ProgressBarSteps.far else { return nil }
        // Two points of the bar, and the second or two the media plays meanwhile.
        return (point, second, 3 + Int(2 * Double(total) / frame.size.width))
    }

    /// Reads the bar until it says what is expected; nil when it does not in time, or no longer can be read.
    private func position(of bar: ScreenElement, when expected: (Int) -> Bool) async throws -> Int? {
        for read in 0..<Self.barReads {
            if read > 0 { try await clock.sleep(for: Self.barRead) }
            try Task.checkCancellation()
            guard let live = try? await accessibility.pin(bar), let now = ScreenIntentResolver.position(of: live) else { return nil }
            if expected(now) { return now }
        }
        return nil
    }

    /// One step of the bar. A bar that offers none gets the arrow key, and only while it holds the focus.
    private func step(_ live: ScreenElement, of bar: ScreenElement, forward: Bool, context: StepContext) async throws {
        let action = forward ? "AXIncrement" : "AXDecrement"
        if live.actions.contains(action) {
            await context.tracker.use(.accessibility)
            do {
                return try await accessibility.perform(action, on: live.id)
            } catch LumiereError.timeout {
                return // It may have worked: the bar says.
            } catch AccessibilityActionError.unconfirmed {
                return
            } catch LumiereError.unsupported {
                // Offered and refused: the key.
            }
        }
        try await bringTargetToFront(bar)
        var focused = try await accessibility.pin(bar)
        if !(await holdsFocus(focused)) {
            await context.tracker.use(.accessibility)
            try await accessibility.focus(focused.id)
            for _ in 0..<Self.focusPolls {
                focused = try await accessibility.pin(bar)
                if await holdsFocus(focused) { break }
                try await clock.sleep(for: Self.frontPoll)
            }
        }
        guard await holdsFocus(focused) else { throw TargetResolutionError.focusMoved(bar.id) }
        try await requireFront(bar)
        try Task.checkCancellation()
        await context.tracker.use(.keys)
        try await input.execute(.press(KeyCombo(key: forward ? "right" : "left")))
    }

    /// How long a hover gets to bring hidden controls back before the click is checked again.
    static let hoverRevealDelay = Duration.milliseconds(250)

    /// The thing hit is a passive surface (a group, an image, a video, a scroll area) of the approved element's
    /// own app, and it holds the approved element: what players and toolbars draw their hidden controls over.
    static func mayHideControls(_ hit: ScreenElement, over approved: ScreenElement) -> Bool {
        guard [.group, .image, .other, .scrollArea].contains(hit.role),
              !["AXSheet", "AXWindow", "AXDialog"].contains(hit.rawRole),
              !["AXDialog", "AXSystemDialog", "AXFloatingWindow"].contains(hit.subrole ?? "") else { return false }
        if let hitApp = hit.app?.pid, let approvedApp = approved.app?.pid, hitApp != approvedApp { return false }
        guard let outer = hit.frame, let inner = approved.frame else { return false }
        return outer.minX <= inner.minX && outer.minY <= inner.minY
            && outer.maxX >= inner.maxX && outer.maxY >= inner.maxY
    }

    /// A click (no button held, nothing dragged): hovering first changes nothing the person did not ask for.
    static func revealsByHovering(_ primitive: InputPrimitive) -> Bool {
        if case .click = primitive { return true }
        return false
    }

    /// Checks that a real click at `point` reaches the approved element.
    ///
    /// The safety check finds no element at some legitimate points (the Dock, the menu bar, an app without
    /// an accessibility tree). Those go ahead, except over a password field, which it would have refused.
    private func confirmPoint(_ point: Point, reaches element: ScreenElement?) async throws -> ScreenElement? {
        if let element { return try await accessibility.pin(element, at: point) }
        if case let .external(front)? = try? await accessibility.frontmostResolution(),
           let hit = try? await accessibility.element(at: point, in: front),
           [hit.rawRole, hit.subrole].contains("AXSecureTextField") {
            throw TargetResolutionError.secureFieldAtPoint
        }
        return nil
    }

    /// Starts the drawn cursor towards `point` in foreground mode, without waiting for it. Nil when nothing
    /// is drawn (background mode, no guide).
    @discardableResult
    private func startPointer(at point: Point, pulse: Bool, context: StepContext) -> PointerTrip? {
        guard !Task.isCancelled, context.style.visibility == .foreground, let pointerGuide else { return nil }
        let trip = PointerTrip(guide: pointerGuide, point: point, pulse: pulse)
        context.pointer.add(trip)
        return trip
    }

    /// Starts the drawn cursor and gives it at most `pointerArrivalCap` to arrive: what a real mouse action
    /// waits before it goes, so the cursor is seen heading there first without holding the action up.
    private func awaitPointer(at point: Point, pulse: Bool, context: StepContext) async {
        guard let trip = startPointer(at: point, pulse: pulse, context: context) else { return }
        await trip.arrival(within: Self.pointerArrivalCap, clock: pointerClock)
    }

    private func logClick(_ route: ClickRoute, element: ElementID?) {
        logSink?.log(.info, category: "ActionExecutor", "click \(route.logLine) element=\(element?.rawValue ?? "-")")
    }

    // MARK: Clicking

    private func performClick(
        target: ActionTarget,
        button: MouseButton,
        count: Int,
        context: StepContext
    ) async throws -> String? {
        switch target {
        case let .point(point):
            try await mouse(
                .click(button: button, at: point, count: count),
                at: point,
                on: context.approvedTarget,
                pulse: true,
                context: context
            )
            logClick(.mouse(.pointTarget), element: context.approvedTarget?.id)
            return nil

        case let .element(elementID):
            let element = try await pinElement(elementID, approvedTarget: context.approvedTarget)
            guard !element.refusesClicks else { throw TargetResolutionError.elementDisabled(elementID) }
            try Task.checkCancellation()
            return try await clickElement(element, approvedID: elementID, button: button, count: count, context: context)

        case .focused:
            let element = try await pinFocusedElement(context.approvedTarget)
            try Task.checkCancellation()
            return try await clickElement(
                element,
                approvedID: context.approvedTarget?.id ?? element.id,
                button: button,
                count: count,
                context: context
            )
        }
    }

    private func withTypedReceiptAdmission<Result: Sendable>(kind: BoundTypedActionKind, element: ScreenElement,
        within window: WindowCaptureIdentity, operation: @Sendable () async throws -> Result) async throws -> Result {
        guard let scoped = accessibility as? any WindowBoundTypedActionAdmitting else {
            return try await operation() // legacy/unbound synthetic readers
        }
        return try await scoped.withTypedActionAdmission(kind: kind, element: element,
                                                          within: window, operation: operation)
    }

    /// The action says set the WHOLE field, unlike typing/caret insertion or
    /// a numeric slider. Compare exactly on the same retained plain-text field.
    /// Returns nil for unrelated or legacy paths, true only when the desired
    /// state was observed (or already held); no replacement route is attempted.
    private func performBoundWholeValue(_ desired: String, into field: ScreenElement,
                                        tracker: StepMetadataTracker) async throws -> Bool? {
        guard [.textField, .textArea].contains(field.role),
              let window = ActionWindowContext.current?.identity,
              let reader = accessibility as? any WindowBoundWholeValueReader else { return nil }
        return try await withTypedReceiptAdmission(kind: .wholeValue, element: field, within: window) {
            // ExistingTextProtection made the complete proposed value from the
            // live pin. A readback of that whole original value is mandatory:
            // the pinned preview can be truncated and must not erase a suffix.
            guard let baseline = field.value, !ObservationValuePolicy.isSecureSingleElement(field),
                  !WrittenFieldReading.isSecure(rawRole: field.rawRole, subrole: field.subrole),
                  !WrittenFieldReading.isMasked(baseline), !ControlCharacterPolicy.containsForbidden(desired),
                  baseline.utf16.count <= 65_536, desired.utf16.count <= 65_536,
                  !Task.isCancelled,
                  let before = try? await reader.compareWholeValue(baseline, of: field, within: window),
                  before.matchesExpected, before.handleGeneration != 0, before.nativeType > 0,
                  !Task.isCancelled else { throw TextInsertionError.inputRefused }

            // String's canonical equivalence is insufficient for whole-value
            // proof: formatting and every UTF-16 code unit must actually agree.
            if baseline.utf16.elementsEqual(desired.utf16) {
                // The same whole value might now belong to a different logical
                // field. Require the exact retained approved identity again.
                guard !Task.isCancelled, (try? await reader.confirmBoundWholeValueAlreadySatisfied(desired, of: field,
                    within: window, expected: before)) == true, !Task.isCancelled else { throw TextInsertionError.inputRefused }
                await tracker.markGoalAlreadySatisfied()
                return true
            }
            do {
                try await reader.replaceBoundWholeValue(desired, before: baseline, of: field, within: window, expected: before)
            } catch TextInsertionError.inputRefused {
                throw TextInsertionError.inputRefused
            } catch let refusal as InputDispatchRefusal {
                throw refusal
            } catch {
                // The provider may have accepted the write before reporting
                // timeout, cancellation or another error. Never replay it.
                throw TextInsertionError.effectUnconfirmed
            }

            // The complete desired value may now be on a different logical
            // field with the same retained generation/type. The exact proof
            // also matches the originally approved field identity and reads
            // the entire new value, in this same lease. Do not retry a write.
            guard !Task.isCancelled,
                  (try? await reader.confirmBoundWholeValueEffect(desired, of: field,
                    within: window, expected: before)) == true, !Task.isCancelled else {
                throw TextInsertionError.effectUnconfirmed
            }
            await tracker.markEffectApplied()
            await tracker.markEvidence(.typedReceipt)
            return true
        }
    }

    private static let boundMenuActionNames: Set<String> = ["expand", "axexpand", "collapse", "axcollapse", "expandcollapse"]

    private func performVisibleFullscreen(_ step: ActionStep, purpose: LocalVisibleMenuPurpose,
                                         approved: ScreenElement?, tracker: StepMetadataTracker) async throws {
        await tracker.localMenuResult(.blockedBeforeCommand)
        guard step.origin == .fastPath, step.id == purpose.stepID,
              case let .performElementAction(id, name) = step.action, name == "AXPress", id == purpose.target.id,
              let reference = step.provenance, reference.snapshotGeneration == purpose.generation,
              reference.referencedElementIDs == [id], let approved, approved.id == id,
              approved.actions.contains("AXPress"), LocalVisibleMenuPurpose.Subject(approved) == purpose.target,
              let scope = ActionWindowContext.current, scope.identity == purpose.window, scope.rootElement == purpose.root,
              let reader = accessibility as? any WindowBoundVisibleMenuInvoking else {
            throw TargetResolutionError.actionNotSent(purpose.target.id, action: "AXPress")
        }
        try Task.checkCancellation()
        try await requireFront(approved)
        let item = try await pinElement(id, approvedTarget: approved)
        guard LocalVisibleMenuPurpose.Subject(item) == purpose.target,
              item.actions.contains("AXPress") else { throw TargetResolutionError.actionNotSent(id, action: name) }
        try await requireFront(item)
        try Task.checkCancellation()
        guard purpose.beginExecutor(step: step.id) else { throw TargetResolutionError.actionNotSent(id, action: name) }
        await tracker.use(.accessibility)
        switch await reader.invokeVisibleFullscreenMenu(item, purpose: purpose) {
        case .notSent: throw TargetResolutionError.actionNotSent(id, action: name)
        case .invocationAccepted, .possiblySent:
            // No fullscreen readback is available: the command may have
            // taken effect already. No generic fallback or completed pulse.
            await tracker.setUsedAccessibilityAction(name)
            await tracker.localMenuResult(.effectUnverified)
            throw TargetResolutionError.actionUnconfirmed(id, action: name)
        }
    }

    private func performWithStateReceipt(_ action: String, on element: ScreenElement, tracker: StepMetadataTracker) async throws {
        let name = action.lowercased()
        if Self.boundMenuActionNames.contains(name),
           let reader = accessibility as? any WindowBoundMenuExpanding {
            let wanted = name == "expand" || name == "axexpand"
            guard name != "expandcollapse", let scope = ActionWindowContext.current, scope.rootElement != nil,
                  scope.identity.pid > 0, scope.identity.token != 0, element.app?.pid == scope.identity.pid,
                  element.role == .menuItem, element.rawRole == "AXMenuItem", element.isEnabled,
                  element.actions.contains(wanted ? "AXExpand" : "AXCollapse"),
                  !(element.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !UnverifiedUndoPolicy.isHistoryControl(element),
                  !WrittenFieldReading.isSecure(rawRole: element.rawRole, subrole: element.subrole) else {
                throw TargetResolutionError.actionNotSent(element.id, action: action)
            }
            switch await reader.setMenuExpansion(wanted, of: element, within: scope.identity, requiring: nil) {
            case let .already(s):
                guard s.expanded == wanted, s.generation != 0, s.rootGeneration != 0 else {
                    throw TargetResolutionError.actionNotSent(element.id, action: action)
                }
                await tracker.markMenuAlreadySatisfied(expanded: s.expanded)
            case let .changed(s):
                guard s.expanded == wanted, s.generation != 0, s.rootGeneration != 0 else {
                    await tracker.markUncertainEffect()
                    throw TargetResolutionError.actionUnconfirmed(element.id, action: action)
                }
                await tracker.markEvidence(.typedReceipt)
            case .notSent: throw TargetResolutionError.actionNotSent(element.id, action: action)
            case .unconfirmed:
                await tracker.markUncertainEffect()
                throw TargetResolutionError.actionUnconfirmed(element.id, action: action)
            }
            return
        }
        let selects = ["axselect", "select"].contains(name)
            || (element.role == .tab && ["axpress", "press"].contains(name))
        if selects, let handled = try await performSelectionReceipt(on: element, tracker: tracker, allowUnsupported: false) {
            guard handled else { throw TargetResolutionError.actionNotSent(element.id, action: "AXSelect") }
            return
        }
        try await performWithCheckboxReceipt(action, on: element, tracker: tracker)
    }

    /// nil: legacy/unbound reader; false: an explicitly absent pattern before
    /// any mutation (only a row-click caller may try its existing mouse route).
    /// true: the requested selected state has been independently observed.
    private func performSelectionReceipt(on element: ScreenElement, tracker: StepMetadataTracker,
                                         allowUnsupported: Bool) async throws -> Bool? {
        guard let evidence = ActionWindowContext.current,
              let reader = accessibility as? any WindowBoundSelectionReader else { return nil }
        return try await withTypedReceiptAdmission(kind: .selection, element: element, within: evidence.identity) {
            guard [.row, .cell, .tab, .radio].contains(element.role), !Task.isCancelled,
                  let reading = try? await reader.selectionState(element, within: evidence.identity), !Task.isCancelled else {
                throw TargetResolutionError.actionNotSent(element.id, action: "AXSelect")
            }
            if case .explicitlyUnsupported = reading, allowUnsupported { return false }
            let window = evidence.identity
            guard case let .known(before) = reading, before.handleGeneration != 0, before.nativeType > 0 else {
                throw TargetResolutionError.actionNotSent(element.id, action: "AXSelect")
            }
            if before.selected {
                // Selection alone is not target identity: the same retained item
                // may now show different content. Refuse rather than dispatch or
                // claim an already-satisfied goal without another scoped proof.
                guard !Task.isCancelled, (try? await reader.confirmBoundSelectedItem(element, within: window, expected: before)) == true,
                      !Task.isCancelled else { throw TargetResolutionError.actionNotSent(element.id, action: "AXSelect") }
                // No mutation or new effect. In a multi-selection UI a redundant
                // Select could also collapse other selections.
                await tracker.markGoalAlreadySatisfied()
                return true
            }
            do {
                try await reader.selectBoundItem(element, within: window, expected: before)
            } catch AccessibilityActionError.notSent {
                throw TargetResolutionError.actionNotSent(element.id, action: "AXSelect")
            } catch let refusal as InputDispatchRefusal {
                throw refusal
            } catch {
                // Even an unexpected "unsupported" here is after admission: it
                // must never fall back to a coordinate click or a second select.
                throw TargetResolutionError.actionUnconfirmed(element.id, action: "AXSelect")
            }
            // The selected bit on the same retained generation is not enough
            // if the provider recycled its logical row/cell content. Reuse the
            // exact selected identity proof within this original lease, rather
            // than a second plain state read. No accepted action can be replayed.
            let selected = BoundSelectionState(selected: true, handleGeneration: before.handleGeneration,
                                               nativeType: before.nativeType)
            guard !Task.isCancelled,
                  (try? await reader.confirmBoundSelectedItem(element, within: window, expected: selected)) == true,
                  !Task.isCancelled else {
                throw TargetResolutionError.actionUnconfirmed(element.id, action: "AXSelect")
            }
            await tracker.markEvidence(.typedReceipt)
            return true
        }
    }

    /// Only a native typed checkbox reader with the original approved window
    /// can certify the state transition. Never infer it from labels, values,
    /// isSelected, focus, other controls or a general change notification.
    private func performWithCheckboxReceipt(_ action: String, on element: ScreenElement,
                                            tracker: StepMetadataTracker) async throws {
        guard element.role == .checkbox,
              ["axpress", "press", "axtoggle", "toggle"].contains(action.lowercased()),
              let evidence = ActionWindowContext.current,
              let reader = accessibility as? any WindowBoundCheckboxReader else {
            try await accessibility.perform(action, on: element.id)
            return
        }
        try await withTypedReceiptAdmission(kind: .checkbox, element: element, within: evidence.identity) {
            let window = evidence.identity
            guard let before = try? await reader.checkboxState(element, within: window), before.handleGeneration != 0, !Task.isCancelled else {
                throw TargetResolutionError.actionNotSent(element.id, action: "AXToggle")
            }
            // Exactly one dispatch, against the independently observed original value.
            do {
                try await reader.toggleCheckbox(element, within: window, expected: before)
            } catch AccessibilityActionError.notSent {
                throw TargetResolutionError.actionNotSent(element.id, action: "AXToggle")
            } catch let refusal as InputDispatchRefusal {
                throw refusal
            } catch {
                // This typed path never falls through to a generic click, even if a
                // provider unexpectedly reports "unsupported" or is interrupted.
                // Only a positively established pre-dispatch refusal is not sent.
                throw TargetResolutionError.actionUnconfirmed(element.id, action: "AXToggle")
            }
            // The opposite bit on the same retained generation may belong to
            // a recycled logical checkbox. Require the exact approved identity
            // and independently observed opposite binary state within this
            // original lease, rather than a second plain state read. From here
            // any failure is UNKNOWN, not permission to replay the toggle.
            guard !Task.isCancelled,
                  (try? await reader.confirmBoundCheckboxEffect(element, within: window, before: before)) == true,
                  !Task.isCancelled else {
                throw TargetResolutionError.actionUnconfirmed(element.id, action: "AXToggle")
            }
            await tracker.markEvidence(.typedReceipt)
        }
    }

    private func clickElement(
        _ element: ScreenElement,
        approvedID: ElementID,
        button: MouseButton,
        count: Int,
        context: StepContext
    ) async throws -> String? {
        let preferred = configuration.preferredClickAction
        let mouseReason: ClickRoute.MouseReason
        // AXPress represents a single primary click only.
        if button == .left && count == 1 && element.actions.contains(preferred) {
            do {
                // Foreground mode: the person sees the cursor head for the target, but the press needs no
                // pointer and goes out at once; the element was pinned just before. The cursor ends its trip
                // during and after the press (the step waits for it before removing it).
                if let frame = element.frame { startPointer(at: frame.center, pulse: true, context: context) }
                try Task.checkCancellation()
                await context.tracker.use(.accessibility)
                try await performWithStateReceipt(preferred, on: element, tracker: context.tracker)
                if !(await context.tracker.snapshot().goalAlreadySatisfied) {
                    logClick(.ax, element: approvedID)
                }
                return preferred
            } catch let refusal as InputDispatchRefusal {
                throw refusal
            } catch let error as ApprovedElementError {
                throw error
            } catch let error as TargetResolutionError {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch LumiereError.cancelled {
                throw LumiereError.cancelled
            } catch LumiereError.elementNotFound {
                throw LumiereError.elementNotFound(element.id)
            } catch LumiereError.timeout {
                // The application may have pressed it and answered late. Count that as applied, so the failure
                // is reported instead of decided again, and never click: a real click could press it twice
                // The next reading of the screen shows what happened.
                logClick(.none(.timeout), element: approvedID)
                if ActionWindowContext.current != nil { throw TargetResolutionError.pressUnconfirmed(approvedID) }
                await context.tracker.markEffectApplied()
                let live = try await accessibility.pin(element)
                if live.value != element.value || live.isSelected != element.isSelected {
                    await context.tracker.markEvidence(.screenChanged)
                    return preferred
                }
                throw TargetResolutionError.pressUnconfirmed(approvedID)
            } catch AccessibilityActionError.unconfirmed {
                // R4: the press was sent and the app answered with an error that is not a refusal (the
                // element left during it, a generic failure). It may have worked, so the same as a timeout.
                logClick(.none(.unconfirmed), element: approvedID)
                if ActionWindowContext.current != nil {
                    throw TargetResolutionError.actionUnconfirmed(approvedID, action: preferred)
                }
                await context.tracker.markEffectApplied()
                let live = try? await accessibility.pin(element)
                if let live, live.value != element.value || live.isSelected != element.isSelected {
                    await context.tracker.markEvidence(.screenChanged)
                    return preferred
                }
                throw TargetResolutionError.actionUnconfirmed(approvedID, action: preferred)
            } catch AccessibilityActionError.notSent {
                // C: nothing was sent, and the app is not answering questions either, so no real click in
                // its place. A plain failure: the next reading of the screen decides what comes next.
                logClick(.none(.notSent), element: approvedID)
                throw TargetResolutionError.actionNotSent(approvedID, action: preferred)
            } catch LumiereError.unsupported {
                // The element refused the action itself: the only failure a real click may stand in for.
                mouseReason = .refused
            } catch {
                // Anything else (no permission, a failure of unknown kind) is not a refusal: a real click in its
                // place would be a silent switch to the mouse. Reported, nothing more sent.
                logClick(.none(.failed), element: approvedID)
                throw TargetResolutionError.clickNotSent(approvedID, action: preferred, reason: Self.describe(error))
            }
        } else {
            mouseReason = element.actions.contains(preferred) ? .buttonOrCount : .noAccessibilityAction
        }

        // A list row or cell with no press (Notes): selecting it is what the click is for, and accessibility
        // does that without the pointer, where the click point may miss (M14, reteste 05:26).
        if button == .left, count == 1, element.role == .row || element.role == .cell,
           try await selectRow(element, approvedID: approvedID, context: context) {
            return Self.selectionAttribute
        }

        // The real mouse stands in only for the approved element itself, at a point inside it; the hit test
        // right before the click (`mouse` → `pin(_:at:)`) then checks that the point still reaches it, in its
        // own window, with nothing of another application over it.
        let point = try ClickRoute.mousePoint(
            for: element, approvedID: approvedID, approvedTarget: context.approvedTarget
        )
        try Task.checkCancellation()
        let unverifiedSelectionFallback = await context.tracker.snapshot().selectionFallbackUnverified
        do {
            try await mouse(
                { .click(button: button, at: $0, count: count) },
                at: point,
                orElse: .freePart,
                on: element,
                pulse: true,
                context: context
            )
        } catch InputDispatchUncertainty.effectUnconfirmed {
            throw InputDispatchUncertainty.effectUnconfirmed
        } catch let refusal as InputDispatchRefusal {
            throw refusal
        } catch let error as ApprovedElementError {
            throw error
        } catch {
            if unverifiedSelectionFallback { throw TargetResolutionError.actionUnconfirmed(approvedID, action: "AXSelect") }
            throw error
        }
        logClick(.mouse(mouseReason), element: approvedID)
        if unverifiedSelectionFallback {
            // The input call returning cannot establish that the row was
            // selected. Never count it as a new verified local effect.
            throw TargetResolutionError.actionUnconfirmed(approvedID, action: "AXSelect")
        }
        return nil
    }

    /// What a row selected through accessibility reports as the action used.
    static let selectionAttribute = "AXSelected"

    /// Selects a row through accessibility, and says whether it is selected now, read again from the row.
    /// For a window-bound action, only an explicit unsupported selection can fall back to a
    /// mouse click. A dispatched selection whose result is unreadable must never be replayed.
    private func selectRow(_ element: ScreenElement, approvedID: ElementID, context: StepContext) async throws -> Bool {
        try await bringTargetToFront(context.approvedTarget)
        if let frame = element.frame { startPointer(at: frame.center, pulse: true, context: context) }
        try Task.checkCancellation()
        await context.tracker.use(.accessibility)
        if let handled = try await performSelectionReceipt(on: element, tracker: context.tracker, allowUnsupported: true) {
            if handled {
                await context.tracker.markEffectApplied()
                if !(await context.tracker.snapshot().goalAlreadySatisfied) {
                    logClick(.axSelect, element: approvedID)
                }
            } else {
                // A positively established missing pattern permits the
                // original mouse click, not a confirmed selection receipt.
                await context.tracker.requireUnverifiedSelectionFallback()
            }
            return handled
        }
        do {
            try await accessibility.select(element.id)
        } catch AccessibilityActionError.notSent where ActionWindowContext.current != nil {
            throw TargetResolutionError.actionNotSent(approvedID, action: "AXSelect")
        } catch LumiereError.unsupported where ActionWindowContext.current != nil {
            return false
        } catch let refusal as InputDispatchRefusal {
            throw refusal
        } catch let error as ApprovedElementError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch LumiereError.cancelled {
            throw LumiereError.cancelled
        } catch LumiereError.elementNotFound {
            if ActionWindowContext.current != nil { throw TargetResolutionError.actionNotSent(approvedID, action: "AXSelect") }
            throw LumiereError.elementNotFound(element.id)
        } catch {
            if ActionWindowContext.current != nil {
                throw TargetResolutionError.actionUnconfirmed(approvedID, action: "AXSelect")
            }
            // On unbound platforms the selection read below decides.
        }
        if ActionWindowContext.current != nil {
            // Select already returned. Absence, identity churn or cancellation during readback
            // cannot prove that the selection had no effect and must not trigger a coordinate click.
            guard !Task.isCancelled, let live = try? await accessibility.pin(element),
                  (live.id == element.id || (live.nativeID != nil && live.nativeID == element.nativeID)), live.isSelected, !Task.isCancelled else {
                throw TargetResolutionError.actionUnconfirmed(approvedID, action: "AXSelect")
            }
        } else {
            try Task.checkCancellation()
            guard let live = try? await accessibility.pin(element), live.isSelected else { return false }
        }
        await context.tracker.markEffectApplied()
        // The selected state was read back from the row itself.
        await context.tracker.markEvidence(.readback)
        logClick(.axSelect, element: approvedID)
        return true
    }

    private func performDrag(from: Point, to: Point, context: StepContext) async throws {
        let tracker = context.tracker
        try await bringTargetToFront(context.approvedTarget)
        await awaitPointer(at: from, pulse: false, context: context)
        try Task.checkCancellation()
        // Both ends before the button goes down: once it is, the drop can no longer be refused cleanly.
        _ = try await confirmPoint(to, reaches: context.approvedDropTarget)
        _ = try await confirmPoint(from, reaches: context.approvedTarget)
        try Task.checkCancellation()
        await tracker.use(.mouse)
        try await input.execute(.moveMouse(to: from))
        try Task.checkCancellation()
        try await input.execute(.mouseDown(button: .left, at: from))
        await tracker.markEffectApplied()
        do {
            // The hand moves in small steps, as a person drags: apps that track a drag (lists, sliders, the
            // Finder) need moves with the button held, which the driver sends as drag events, not one jump.
            // The drawn cursor follows along to the destination.
            startPointer(at: to, pulse: false, context: context)
            try await clock.sleep(for: DragPath.pauseAfterPress)
            for point in DragPath.points(from: from, to: to) {
                try Task.checkCancellation()
                try await input.execute(.moveMouse(to: point))
                try await clock.sleep(for: DragPath.stepInterval)
            }
            try Task.checkCancellation()
            try await input.execute(.mouseUp(button: .left, at: to))
        } catch {
            // Platform-specific cleanup only. A Windows global keyboard or cursor must not
            // receive new Escape/move events after the user interrupts the turn.
            let inputDriver = input
            let released = await Task.detached(priority: .userInitiated) {
                await inputDriver.cancelDrag(button: .left, origin: from)
            }.value
            logSink?.log(.info, category: "ActionExecutor", released
                ? "drag cancelled: button released using platform cleanup"
                : "drag cancelled: button release could not be confirmed")
            await eventBus?.publish(.assistantSpeech(released
                ? SpokenMessages.dragStopped()
                : appText("Arraste interrompido. Não confirmei que o botão do rato foi libertado.",
                          "Drag interrupted. I couldn't confirm that the mouse button was released.")))
            if ActionWindowContext.current != nil {
                // A verified-window drag already emitted its known mouse-down.
                // Keep only the existing release-only platform cleanup; a
                // failed remainder cannot grant another drag attempt.
                throw InputDispatchUncertainty.effectUnconfirmed
            }
            throw error
        }
    }

    // MARK: Focus

    /// Asks for the focus and returns the element the text was approved for. Whether it really got the focus
    /// is checked by `write`, right before each group of keystrokes.
    private func focusTarget(_ target: ActionTarget, context: StepContext) async throws -> ScreenElement {
        switch target {
        case let .point(point):
            guard let approved = context.approvedTarget else { throw TargetResolutionError.noFocusedElement }
            let live = try await mouse(
                .click(button: .left, at: point, count: 1), at: point, on: approved, pulse: true,
                textFocusOnly: true, context: context
            )
            await context.tracker.markEffectApplied()
            return live ?? approved

        case let .element(elementID):
            let element = try await pinEnabledElement(elementID, approvedTarget: context.approvedTarget)
            try Task.checkCancellation()
            do {
                await context.tracker.use(.accessibility)
                try await accessibility.focus(element.id)
            } catch let refusal as InputDispatchRefusal {
                throw refusal
            } catch is CancellationError {
                throw CancellationError()
            } catch LumiereError.cancelled {
                throw LumiereError.cancelled
            } catch LumiereError.elementNotFound {
                // The control is gone; whatever is at its old position was never approved, unless the page put it there.
                if let other = await successor(of: element, byName: true) { return other }
                throw LumiereError.elementNotFound(element.id)
            } catch {
                guard let frame = element.frame else {
                    throw error
                }
                try await mouse(
                    .click(button: .left, at: frame.center, count: 1),
                    at: frame.center,
                    on: element,
                    pulse: true,
                    textFocusOnly: true,
                    context: context
                )
                await context.tracker.markEffectApplied()
            }
            return element

        case .focused:
            return try await confirmFocus(context.approvedTarget)
        }
    }

    /// Checks that keyboard input still goes to `target`, and returns it as it is now. Without an approved
    /// element there is no proof of where the keys would land, so nothing is sent.
    ///
    /// The field that took the place of the approved one (`ReplacedField`) is returned instead of it. `forKey`: a key acts
    /// on the field instead of writing in it, so it follows only from one search field to another.
    private func confirmFocus(
        _ target: ScreenElement?, sameElement: Bool = false, forKey: Bool = false
    ) async throws -> ScreenElement {
        guard let target else { throw TargetResolutionError.noFocusedElement }
        var why: any Error = TargetResolutionError.focusMoved(target.id)
        do {
            let live = try await pinAnswered(target)
            if await takesKeys(live, sameElement: sameElement) { return live }
        } catch let error as ApprovedElementError {
            why = error
        }
        if Self.isGone(why), FieldFinder.isTextField(target) {
            // Another field may be on its way.
            return try await awaitFocus(target, sameElement: sameElement, forKey: forKey)
        }
        if let other = await successor(of: target, forKey: forKey, byName: false) {
            logReplaced(target)
            return other
        }
        throw why
    }

    /// `confirmFocus` for right after a focus request or an activation, which applications carry out late. So does a page
    /// that puts another field in the place of the approved one: between the two, neither has the focus.
    private func awaitFocus(
        _ target: ScreenElement, sameElement: Bool = false, forKey: Bool = false
    ) async throws -> ScreenElement {
        var live = target
        var why: any Error = TargetResolutionError.focusMoved(target.id)
        for poll in 0...Self.focusPolls {
            if poll > 0 { try await clock.sleep(for: Self.frontPoll) }
            // One that is gone does not come back.
            if !Self.isGone(why) {
                do {
                    live = try await pinAnswered(live)
                    if await takesKeys(live, sameElement: sameElement) { return live }
                } catch let error as ApprovedElementError {
                    why = error
                }
            }
            if let other = await successor(of: live, forKey: forKey, byName: Self.isGone(why)) {
                logReplaced(live)
                return other
            }
            // Only a field that left may have another one on its way.
            if why is ApprovedElementError, !Self.isGone(why) || !FieldFinder.isTextField(live) { throw why }
        }
        throw why
    }

    private static func isGone(_ error: any Error) -> Bool {
        if case ApprovedElementError.vanished = error { true } else { false }
    }

    /// The field with the keyboard focus, when it is the one the page put in the place of `field`.
    private func successor(of field: ScreenElement, forKey: Bool = false, byName: Bool) async -> ScreenElement? {
        guard FieldFinder.isTextField(field), let app = field.app, await isFrontmost(app),
              let other = try? await accessibility.pinFocused(inWindowOf: field),
              ReplacedField.isSuccessor(other, of: field, byName: byName),
              !forKey || (FieldFinder.isSearch(field) && FieldFinder.isSearch(other)) else { return nil }
        return other
    }

    private func logReplaced(_ field: ScreenElement) {
        logSink?.log(.info, category: "ActionExecutor", "field replaced by the page element=\(field.id.rawValue)")
    }

    /// Whether the keyboard focus is on `live`, by its own word or by its application's.
    ///
    /// The screen reading takes the focus from the element the application names, and some elements it names
    /// (a display, a whole area) never say so themselves; an application may also hand out another object for the
    /// same element on each request. So before giving the focus up, the application is asked again, and its answer
    /// counts only when it is the approved element by everything that identifies one, in the application in front.
    /// A password field never counts this way.
    private func holdsFocus(_ live: ScreenElement) async -> Bool {
        if live.isFocused { return true }
        guard let app = live.app, live.frame != nil, await isFrontmost(app),
              let named = try? await accessibility.focusedElementNow(in: app), named.frame != nil,
              !ObservationValuePolicy.isSecureSingleElement(named),
              !ObservationValuePolicy.isSecureSingleElement(live) else { return false }
        return ElementIdentity.mismatch(approved: live, live: named) == nil
    }

    /// Whether keys may go out for `live`: it holds the focus, or neither it nor what holds the focus now takes
    /// text, and both are in the same window of the application in front. An app that opens moves its focus from one
    /// part of its window to another (Calculator: a group, then a scroll area), and the keys go to the same place.
    /// With `sameElement`, only the element itself counts.
    private func takesKeys(_ live: ScreenElement, sameElement: Bool) async -> Bool {
        if await holdsFocus(live) { return true }
        guard !sameElement, !Self.takesText(live), let app = live.app, await isFrontmost(app),
              let beside = try? await accessibility.focusedElementBeside(live) else { return false }
        return !Self.takesText(beside)
    }

    /// Return, Enter, the space bar and the two delete keys act on whatever has the focus, modifiers or not.
    private static func actsOnFocus(_ combo: KeyCombo) -> Bool {
        ["return", "enter", "space", "delete", "forward-delete"].contains(combo.key.lowercased())
    }

    private static func takesText(_ element: ScreenElement) -> Bool {
        [.textField, .textArea, .comboBox].contains(element.role)
            || ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(element.rawRole)
            || ObservationValuePolicy.isSecureSingleElement(element)
    }

    /// `pin` for the focus checks before keys, when the application may simply be busy.
    ///
    /// The reader reports a read the application did not answer in time as `LumiereError.timeout`. Right
    /// after a group of keys that is usually the application still handling them, not a moved focus, and a
    /// read changes nothing on screen, so it is asked again, `unansweredFocusReads` times at most. Every other
    /// answer (another element, a moved focus, a vanished field) is final at once. When the application never
    /// answers, the step fails before any further key, with a reason that says so.
    private func pinAnswered(_ target: ScreenElement) async throws -> ScreenElement {
        var unanswered = 0
        while true {
            do {
                return try await accessibility.pin(target)
            } catch LumiereError.timeout {
                unanswered += 1
                guard unanswered < Self.unansweredFocusReads else { throw TargetResolutionError.focusUnanswered(target.id) }
                try await clock.sleep(for: Self.unansweredFocusPause)
            }
        }
    }

    // MARK: Writing text

    /// Writes `text` at the focus the way the person chose: real fast typing, or the whole text at once.
    ///
    /// Text from the model reaches this point only after the safety check approved the step, and a secure
    /// field is refused there; the inserter refuses one again on its own. Keystrokes follow the keyboard focus
    /// wherever it goes, so `field` must have it before every group.
    /// With `byKeys` the text always goes as keys: it follows a shortcut, and the two arrive in order only by the same way.
    /// `replaces`: the text takes the place of what the field holds. Returns the field that got the text: `field`, or the one
    /// the page put in its place.
    private func write(
        _ text: String, into field: ScreenElement, byKeys: Bool = false, replaces: Bool = false, context: StepContext
    ) async throws -> ScreenElement {
        guard !text.isEmpty else { return field }
        // R1: the safety check refuses it first; this holds for any caller that skipped it.
        guard !ControlCharacterPolicy.containsForbidden(text) else { throw TargetResolutionError.controlCharacter }
        // B: with no application known, a direct insertion would go to whatever has the focus system-wide.
        guard context.approvedTarget?.app != nil else { throw TargetResolutionError.noApplicationForField }

        // Any other control reads only the first character of a keyboard event, so it gets one event per character.
        let keys = Self.takesTextInBlocks(field) ? nil : Self.keysOneByOne(text, limit: typingPacing.insertThreshold)
        let plan: TypingPlan = if context.style.typingMode == .paste {
            .insertAtOnce
        } else if let keys {
            .groups(keys, interval: max(Self.keyInterval, typingPacing.characterInterval))
        } else {
            TypingPlan.make(text, pacing: typingPacing)
        }

        if context.style.visibility == .foreground, let pointerGuide {
            // Only a drawing: the keys do not wait for it, and it is over before the cursor is removed.
            let center = context.approvedTarget?.frame?.center
            context.pointer.add(Task {
                guard !Task.isCancelled else { return }
                await pointerGuide.beginTyping(near: center)
            })
        }

        switch plan {
        case let .groups(groups, interval):
            return try await typeGroups(
                groups, interval: interval > .zero ? interval : nil, into: field, replaces: replaces, context: context)

        case .insertAtOnce:
            inserting: if let textInserter, !byKeys {
                let focused = try await awaitFocus(field)
                try Task.checkCancellation()
                if Self.needsSelecting(focused, insteadOf: field, replaces: replaces) { break inserting }
                do {
                    await context.tracker.use(.accessibility)
                    try await textInserter.insert(text, in: context.approvedTarget?.app, into: focused)
                    await context.tracker.markEffectApplied()
                    return focused
                } catch TextInsertionError.notApplied {
                    // Nothing changed on screen, so writing it another way cannot duplicate it.
                } catch TextInsertionError.focusChanged {
                    // N7: the focus is on another element. Nothing was inserted, but keystrokes would follow
                    // the same focus, so the step stops here.
                    throw TargetResolutionError.focusMoved(field.id)
                } catch is CancellationError {
                    await context.tracker.markEffectApplied()
                    throw CancellationError()
                } catch LumiereError.cancelled {
                    await context.tracker.markEffectApplied()
                    throw LumiereError.cancelled
                }
            }
            // One burst, but every line break is a Return that can move the focus: the text after it is
            // checked like a group of its own.
            return try await typeGroups(
                keys ?? TypingPlan.splittingLineBreaks(text),
                interval: keys == nil ? nil : Self.keyInterval,
                into: field,
                replaces: replaces,
                context: context
            )
        }
    }

    // MARK: Replacing what a field holds

    /// Whether there may be something to replace: a text field, not known to be empty. A field that takes several lines is a
    /// document unless the router said it searches, and only what the router marked gets here.
    private static func holdsReplaceableText(_ field: ScreenElement) -> Bool {
        takesTextInBlocks(field) && field.value?.isEmpty != true
    }

    /// Whether what `focused` holds is still to be selected: the page put it in the place of `field`, which was.
    private static func needsSelecting(_ focused: ScreenElement, insteadOf field: ScreenElement, replaces: Bool) -> Bool {
        replaces && focused.id != field.id && holdsReplaceableText(focused)
    }

    /// Selects everything in `field`, so that the next text typed takes its place. The same checks as for any key come right
    /// before it: elsewhere the shortcut would select a page or a whole list.
    /// Returns the field where it was done.
    /// `isReplacement`: `field` is already the one the page put in the place of the approved one.
    private func selectAll(
        in field: ScreenElement, isReplacement: Bool = false, context: StepContext
    ) async throws -> ScreenElement {
        // B: `write` refuses it too, but that is after the shortcut.
        guard context.approvedTarget?.app != nil else { throw TargetResolutionError.noApplicationForField }
        try await bringTargetToFront(context.approvedTarget)
        let focused = try await awaitFocus(field, sameElement: true)
        // The step was judged on a field that looked empty, or on another field's text: nobody was asked about a text that
        // shows up now. Only a search on one line is typed over all the time.
        let seen = context.approvedTarget?.value
        let isAnotherText = (isReplacement || focused.id != field.id)
            && !ElementIdentity.isSameValue(seen, focused.value, approvedIsRedacted: true)
        if focused.value?.isEmpty == false, seen?.isEmpty == true || isAnotherText,
           !FieldFinder.isSearch(focused) || ExistingTextProtection.isMultiline(focused) {
            throw LumiereError.invalidInput(ExistingTextProtection.unseenTextReason)
        }
        try await requireFront(context.approvedTarget)
        try Task.checkCancellation()
        await context.tracker.use(.keys)
        try await input.execute(.press(Self.selectAllKey))
        await context.tracker.markEffectApplied()
        return focused
    }

    // MARK: Typing outside a text field

    /// The wait between two keys sent to something that is not a text field. A text field needs none.
    ///
    /// Not measured yet: Calculator took 47*12= key by key and showed 564 (21/12/2026), but with whole steps in
    /// between. This is `TypingPacing.minimumInterval`, the shortest wait the paced typing already uses.
    static let keyInterval = Duration.milliseconds(10)

    /// Whether `field` is a text field, which takes a whole block from one keyboard event.
    static func takesTextInBlocks(_ field: ScreenElement) -> Bool {
        [ElementRole.textField, .textArea, .comboBox].contains(field.role)
            || WrittenTextCheck.textRawRoles.contains(field.rawRole)
    }

    /// `text` as one key per visible character; nil past `limit` characters. Nobody types that much into a
    /// calculator: it is an editor whose role is not a text field's, and it keeps the blocks.
    ///
    /// A sum loses its spaces and gets the signs a keyboard has: × ÷ − are on no key.
    static func keysOneByOne(_ text: String, limit: Int) -> [String]? {
        let characters = Array(text.precomposedStringWithCanonicalMapping)
        guard characters.count <= limit else { return nil }
        return (sumKeys(characters) ?? characters).map { String($0) }
    }

    /// The keys of an arithmetic sum, nil for any other text (a phone or a card number has no sign of a sum). A line
    /// break stays: it is the Return key, which gives the result too.
    private static func sumKeys(_ characters: [Character]) -> [Character]? {
        let keys: [Character] = characters.filter { !$0.isWhitespace || $0.isNewline }.map {
            switch $0 {
            case "×": "*"
            case "÷": "/"
            case "−": "-"
            default: $0
            }
        }
        guard keys.allSatisfy({ $0.isNewline || "0123456789+-*/=().,%".contains($0) }),
              keys.contains(where: { "0123456789".contains($0) }),
              keys.contains(where: { "+*/=".contains($0) }) else { return nil }
        return keys
    }

    // MARK: Reading the text back (N3)

    /// The pause before the field is read again, and before the second reading when keys may still be on their way.
    /// Both together stay within 150 ms; the reader's own reading is short too.
    static let writtenTextPause = Duration.milliseconds(60)

    /// Why a step that wrote text failed when the text was not in the field right after (N3).
    static let textNotKeptReason = "The text did not stay in the field: it was empty or unchanged right after writing"

    /// The click was not sent because something else is drawn where it would land.
    static func isCovered(_ reason: String) -> Bool { reason.hasPrefix(coveredReason) }
    private static let coveredReason = "Approved element is covered at the click position"
    /// The same, by another window: the pointer over the target would bring nothing back.
    static func isUnderWindow(_ reason: String) -> Bool { reason.hasPrefix(coveredReason + byWindow) }
    private static let byWindow = " by another window"

    /// Whether `reason` is the failure of `confirmWritten`.
    static func isTextNotKept(_ reason: String) -> Bool {
        reason.hasPrefix(textNotKeptReason)
    }

    /// Reads the field once more right after writing into it (N3): the step fails when the text is not
    /// there. From a retest: a field that loses the focus and clears itself got "Pronto" with nothing in it.
    ///
    /// Only text fields are read, never a secure one or one that shows its value masked (`WrittenTextCheck`). A
    /// reader that cannot read the field again, or a reading that fails, changes nothing: the step stays as it was.
    /// After `type`, keys may still be on their way when the field is still focused and unchanged, so it is read
    /// one more time, after the same short pause; a field that lost the focus is final at once.
    ///
    /// A page may have put another field in the place of this one, which is then empty or gone: the text is looked for in
    /// the field with the focus too (`ReplacedField`). Returns the field the text was seen in, nil when it was not seen.
    private func confirmWritten(
        _ text: String, into field: ScreenElement, before: String?, typed: Bool
    ) async throws -> ScreenElement? {
        guard accessibility.readsWrittenFields,
              WrittenTextCheck.shouldRead(text: text, field: field, typed: typed) else { return nil }
        let attempts = typed ? 2 : 1
        for attempt in 1...attempts {
            try await clock.sleep(for: Self.writtenTextPause)
            try Task.checkCancellation()
            let reading: WrittenFieldReading
            do {
                reading = try await accessibility.readWrittenField(field)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                logSink?.log(.info, category: "ActionExecutor", "written text not read back element=\(field.id.rawValue)")
                return nil
            }
            guard case let .read(value, isFocused) = reading else { return nil }
            let lost: Bool
            if let value {
                lost = WrittenTextCheck.isLost(written: text, before: before, now: value)
            } else {
                // Nothing to compare: after `type`, a field without the focus is where the keys did not stay.
                lost = typed && !isFocused
            }
            guard lost else {
                guard isFocused, ReplacedField.holds(text, value: value) else { return nil }
                var written = field
                written.value = value
                written.isFocused = true
                return written
            }
            var isReplaced = false
            // A field that still holds what it held is the one on screen, unless it is gone.
            let mayBeReplaced = WrittenTextCheck.folded(value ?? "").isEmpty ? true : await hasLeft(field)
            if mayBeReplaced, !isFocused || attempt == attempts, let other = await successor(of: field, byName: true) {
                if ReplacedField.holds(text, other) {
                    logReplaced(field)
                    return other
                }
                isReplaced = other.id != field.id
            }
            if typed, isFocused || isReplaced, attempt == 1 { continue }
            logSink?.log(.info, category: "ActionExecutor",
                         "written text not kept element=\(field.id.rawValue) focused=\(isFocused) typed=\(typed)")
            throw TargetResolutionError.textNotKept(field.id)
        }
        return nil
    }

    private func hasLeft(_ field: ScreenElement) async -> Bool {
        do {
            _ = try await accessibility.pin(field)
            return false
        } catch {
            return Self.isGone(error)
        }
    }

    /// Sends `groups` in order, `interval` apart. Before each one, the last checks are that `field` still has
    /// the focus and its application is still in front; if not, the step stops where it is, and what was sent
    /// is not sent again.
    private func typeGroups(
        _ groups: [String],
        interval: Duration?,
        into field: ScreenElement,
        replaces: Bool,
        context: StepContext
    ) async throws -> ScreenElement {
        try await bringTargetToFront(context.approvedTarget)
        // A space or a line break typed on a button presses it.
        let acts = groups.contains { $0.contains(where: \.isWhitespace) }
        var focused = try await awaitFocus(field, sameElement: acts)
        if Self.needsSelecting(focused, insteadOf: field, replaces: replaces) {
            focused = try await selectAll(in: focused, isReplacement: true, context: context)
        }
        await context.tracker.use(.keys)
        for (index, group) in groups.enumerated() {
            if index > 0 {
                if let interval { try await clock.sleep(for: interval) }
                // Checked against its previous state, so a field that grows with the text stays the same one.
                focused = try await confirmFocus(focused, sameElement: acts)
            }
            try await requireFront(context.approvedTarget)
            try Task.checkCancellation()
            try await sendKeys(group, tracker: context.tracker)
        }
        return focused
    }

    /// One keyboard burst. Cancellation during it counts as applied: the driver may have posted some of it.
    ///
    /// A line break goes out as the Return key, not as a Unicode character: fields and chats act on the key.
    /// A Tab goes out as the Tab key, which a note writes as text and a form uses to move to the next field.
    private func sendKeys(_ text: String, tracker: StepMetadataTracker) async throws {
        do {
            for piece in TypingPlan.splittingLineBreaks(text) {
                try Task.checkCancellation()
                if TypingPlan.isLineBreak(piece) {
                    try await input.execute(.press(Self.returnKey))
                } else if TypingPlan.isTab(piece) {
                    try await input.execute(.press(Self.tabKey))
                } else {
                    try await input.execute(.typeText(piece))
                }
                await tracker.markEffectApplied()
            }
        } catch is CancellationError {
            await tracker.markEffectApplied()
            throw CancellationError()
        } catch LumiereError.cancelled {
            await tracker.markEffectApplied()
            throw LumiereError.cancelled
        }
    }

    // swiftlint:disable:next force_try
    private static let returnKey = try! KeyCombo(key: "return")
    // swiftlint:disable:next force_try
    private static let selectAllKey = try! KeyCombo(key: "a", modifiers: [.command])
    // swiftlint:disable:next force_try
    private static let tabKey = try! KeyCombo(key: "tab")
    // swiftlint:disable:next force_try
    private static let escapeKey = try! KeyCombo(key: "escape")

    /// Why text with a control character is refused (R1), for the journal and the planner.
    static let controlCharacterReason =
        "Text contains a control character that could act as a key, so nothing was typed"

    // MARK: Resolving approved elements

    /// Where to act, and the approved element that has to be there (nil when none was seen at the point).
    private func resolvePoint(
        for target: ActionTarget,
        approvedTarget: ScreenElement?
    ) async throws -> (Point, ScreenElement?) {
        switch target {
        case let .point(point):
            return (point, approvedTarget)
        case let .element(elementID):
            let element = try await pinEnabledElement(elementID, approvedTarget: approvedTarget)
            guard let frame = element.frame else {
                throw TargetResolutionError.missingFrame(elementID)
            }
            return (frame.center, element)
        case .focused:
            let element = try await pinFocusedElement(approvedTarget)
            guard let frame = element.frame else {
                throw TargetResolutionError.missingFrame(approvedTarget?.id ?? element.id)
            }
            return (frame.center, element)
        }
    }

    /// Returns the live handle of the element the safety check approved, without a new tree reading.
    private func pinElement(_ id: ElementID, approvedTarget: ScreenElement?) async throws -> ScreenElement {
        guard let approvedTarget, approvedTarget.id == id else {
            throw TargetResolutionError.targetNotApproved(id)
        }
        return try await accessibility.pin(approvedTarget)
    }

    private func pinEnabledElement(_ id: ElementID, approvedTarget: ScreenElement?) async throws -> ScreenElement {
        let element = try await pinElement(id, approvedTarget: approvedTarget)
        guard element.isEnabled else {
            throw TargetResolutionError.elementDisabled(id)
        }
        return element
    }

    private func pinFocusedElement(_ approvedTarget: ScreenElement?) async throws -> ScreenElement {
        guard let approvedTarget else {
            throw TargetResolutionError.noFocusedElement
        }
        let element = try await pinEnabledElement(approvedTarget.id, approvedTarget: approvedTarget)
        guard await holdsFocus(element) else {
            throw TargetResolutionError.focusMoved(approvedTarget.id)
        }
        return element
    }

    private func cooperativeWait(milliseconds: Int) async throws {
        guard milliseconds > 0 else { return }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(milliseconds))
        let slice = configuration.waitSliceDuration

        while true {
            try Task.checkCancellation()
            let now = clock.now
            guard now < deadline else { return }
            let remaining = now.duration(to: deadline)
            let sleepDuration = remaining < slice ? remaining : slice
            try await Task.sleep(for: sleepDuration)
        }
    }

    private static func describe(_ error: Error) -> String {
        if let approvalError = error as? ApprovedElementError {
            switch approvalError {
            case let .vanished(id):
                return "Approved element is no longer on screen: \(id.rawValue)"
            case let .changed(id, attribute):
                return "Approved element changed before the action: \(id.rawValue) (\(attribute))"
            case let .covered(id):
                return "\(coveredReason): \(id.rawValue)"
            }
        }
        if let resolutionError = error as? TargetResolutionError {
            switch resolutionError {
            case let .underWindow(id, _):
                return "\(coveredReason)\(byWindow): \(id.rawValue)"
            case let .targetNotApproved(id):
                return "Element was not approved for this action: \(id.rawValue)"
            case let .clickNotSent(id, action, reason):
                return "\(action) failed (\(reason)) and a real click was not allowed in its place: \(id.rawValue)"
            case let .focusMoved(id):
                return "Keyboard focus left the approved element: \(id.rawValue)"
            case .seekUnconfirmed:
                return "The progress bar did not move to the asked time"
            case let .elementDisabled(id):
                return "Element is disabled: \(id.rawValue)"
            case .noFocusedElement:
                return "No focused element available"
            case .noApprovedApplication:
                return "No application known to be in front"
            case .noApplicationForField:
                return "No application known for the approved field"
            case .secureFieldAtPoint:
                return "Refusing to act on a secure field that was not part of the approval"
            case let .missingFrame(id):
                return "Element has no screen frame: \(id.rawValue)"
            case let .appNotInFront(name):
                return "Could not bring \(name) to the front"
            case let .appLeftFront(name):
                return "\(name) is no longer in front, so nothing more was sent"
            case let .pressUnconfirmed(id):
                return "Press did not answer in time and may have worked: \(id.rawValue)"
            case let .actionUnconfirmed(id, action):
                return "\(action) was sent without a clear answer and may have worked: \(id.rawValue)"
            case let .actionNotSent(id, action):
                return "\(action) was not sent because the application did not answer; nothing was done: \(id.rawValue)"
            case .controlCharacter:
                return controlCharacterReason
            case let .focusUnanswered(id):
                return "The application did not answer whether \(id.rawValue) still has the focus, so nothing more was typed"
            case let .textNotKept(id):
                return "\(textNotKeptReason): \(id.rawValue)"
            }
        }
        if let lumiereError = error as? LumiereError {
            switch lumiereError {
            case let .permissionDenied(permission):
                return "Permission denied: \(permission.rawValue)"
            case let .elementNotFound(id):
                return "Element not found: \(id.rawValue)"
            case let .invalidInput(message):
                return message
            case let .unsupported(message):
                return message
            case let .providerUnavailable(message):
                return message
            case let .missingCapability(message):
                return message
            case let .network(message):
                return message
            case let .http(status, preview):
                return "HTTP \(status): \(preview)"
            case let .decoding(message):
                return message
            case let .system(operation, code):
                return "\(operation) failed with OSStatus \(code)"
            case .timeout:
                return "Timed out"
            case .cancelled:
                return "Cancelled"
            }
        }
        return String(describing: error)
    }
}

// MARK: - Click route

/// Which way a click reached the screen, and why: the rule for when the real mouse may stand in for the
/// accessibility press, and the log line that says which one was used (`click path=ax|mouse|none reason=…`).
///
/// The rule: a left single click goes by accessibility when the element offers the action. The real mouse is used
/// only when (1) the element offers no accessibility press, or the click is not one (right button, double click),
/// or the element refused the press itself (`LumiereError.unsupported`); and (2) the element is the one the
/// safety check approved; and (3) the click point lies inside its frame, and the hit test right before the click
/// still reaches it there, in its own window, with no other application's window over it. Any other failure of the
/// press (a timeout, an unclear answer, no answer, no permission, an unknown error) never turns into a real click:
/// it is reported and nothing more is sent.
enum ClickRoute: Equatable, Sendable {
    enum MouseReason: String, Sendable {
        /// The element has no accessibility press.
        case noAccessibilityAction = "no-ax-action"
        /// A right click or a double click, which accessibility has no press for.
        case buttonOrCount = "button-or-count"
        /// The element refused the press.
        case refused = "ax-refused"
        /// The target is a point, not an element.
        case pointTarget = "point-target"
    }

    enum FailureReason: String, Sendable {
        case timeout = "ax-timeout"
        case unconfirmed = "ax-unconfirmed"
        case notSent = "ax-not-sent"
        case failed = "ax-failed"
    }

    case ax
    /// A list row selected through accessibility instead of clicked (M14).
    case axSelect
    case mouse(MouseReason)
    /// The press failed and no real click was sent in its place.
    case none(FailureReason)

    var logLine: String {
        switch self {
        case .ax: "path=ax reason=ax-press"
        case .axSelect: "path=ax reason=ax-select"
        case let .mouse(reason): "path=mouse reason=\(reason.rawValue)"
        case let .none(reason): "path=none reason=\(reason.rawValue)"
        }
    }

    /// Where the real mouse may click `element`: the centre of its frame, provided it is the approved element
    /// and the point lies inside a frame that has an area. Throws otherwise, and nothing is clicked.
    static func mousePoint(
        for element: ScreenElement,
        approvedID: ElementID,
        approvedTarget: ScreenElement?
    ) throws -> Point {
        guard let approvedTarget, approvedTarget.id == approvedID else {
            throw TargetResolutionError.targetNotApproved(approvedID)
        }
        guard let frame = element.frame, frame.size.width > 0, frame.size.height > 0 else {
            throw TargetResolutionError.missingFrame(approvedID)
        }
        let point = frame.center
        guard frame.contains(point) else {
            throw TargetResolutionError.missingFrame(approvedID)
        }
        return point
    }
}

// MARK: - Drag path

/// The moves of a drag: small steps from the press to the drop instead of one jump.
public enum DragPath {
    /// The wait after the button goes down, before the first move: apps start a drag on a press that rests.
    public static let pauseAfterPress = Duration.milliseconds(30)
    /// The wait after each move.
    public static let stepInterval = Duration.milliseconds(8)
    /// About one move every 16 points, between 6 and 24 moves.
    static let pointsPerStep = 16.0
    static let minimumSteps = 6
    static let maximumSteps = 24

    /// The points the pointer passes through after the press, evenly spaced, the destination last.
    public static func points(from start: Point, to end: Point) -> [Point] {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance.isFinite else { return [end] }
        let steps = min(maximumSteps, max(minimumSteps, Int((distance / pointsPerStep).rounded(.up))))
        return (1...steps).map { index in
            if index == steps { return end }
            let fraction = Double(index) / Double(steps)
            return Point(x: start.x + dx * fraction, y: start.y + dy * fraction)
        }
    }
}

// MARK: - Drawn cursor

/// The drawn cursor on its way to a point, travelling in its own task while the step goes on.
final class PointerTrip: @unchecked Sendable {
    private let lock = NSLock()
    private var arrived = false
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var task: Task<Void, Never>?

    init(guide: any PointerGuide, point: Point, pulse: Bool) {
        let task = Task { [weak self] in
            defer { self?.arrive() }
            guard !Task.isCancelled else { return }
            await guide.travel(to: point)
            if pulse, !Task.isCancelled { await guide.click() }
        }
        lock.withLock { self.task = task }
    }

    var hasArrived: Bool { lock.withLock { arrived } }

    /// Returns once the cursor has arrived, or after `cap` on `clock`, whichever comes first.
    func arrival(within cap: Duration, clock: any Clock<Duration>) async {
        let id = UUID()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let waiting = lock.withLock { () -> Bool in
                guard !arrived else { return false }
                waiters[id] = continuation
                return true
            }
            guard waiting else { continuation.resume(); return }
            Task { [weak self] in
                try? await clock.sleep(for: cap)
                self?.resume(id)
            }
        }
    }

    /// Waits for the whole trip, the pulse included.
    func settle() async {
        let task = lock.withLock { self.task }
        await task?.value
    }

    /// Cuts the trip short: the drawn cursor stops where it is.
    func cancel() {
        lock.withLock { task }?.cancel()
    }

    private func arrive() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            arrived = true
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        waiting.forEach { $0.resume() }
    }

    private func resume(_ id: UUID) {
        lock.withLock { waiters.removeValue(forKey: id) }?.resume()
    }
}

/// The trips of the drawn cursor started during one step, settled before the cursor is removed.
final class StepPointer: @unchecked Sendable {
    private let lock = NSLock()
    private var trips: [PointerTrip] = []
    private var drawings: [Task<Void, Never>] = []
    private var cancelled = false

    func add(_ trip: PointerTrip) {
        let shouldCancel = lock.withLock { trips.append(trip); return cancelled }
        if shouldCancel { trip.cancel() }
    }
    func add(_ drawing: Task<Void, Never>) {
        let shouldCancel = lock.withLock { drawings.append(drawing); return cancelled }
        if shouldCancel { drawing.cancel() }
    }

    func settle() async {
        for trip in lock.withLock({ trips }) { await trip.settle() }
        for drawing in lock.withLock({ drawings }) { await drawing.value }
    }

    func cancel() {
        let pending = lock.withLock { cancelled = true; return (trips, drawings) }
        pending.0.forEach { $0.cancel() }
        pending.1.forEach { $0.cancel() }
    }
}

/// The drawn cursor of a request's last step, ending its trip after the step came back.
final class PointerTrail: @unchecked Sendable {
    private let lock = NSLock()
    private var ending: Task<Void, Never>?

    func follow(_ pointer: StepPointer, guide: (any PointerGuide)?) {
        guard let guide else { return }
        let task = Task {
            await pointer.settle()
            await guide.finish()
        }
        lock.withLock { ending = task }
    }

    /// Returns once the cursor is off the screen; at once when there is none.
    func end() async {
        guard let task = lock.withLock({ ending }) else { return }
        await task.value
        lock.withLock { if ending == task { ending = nil } }
    }
}
