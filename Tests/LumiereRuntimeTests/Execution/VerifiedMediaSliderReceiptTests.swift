import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Window-bound media slider receipt")
struct VerifiedMediaSliderReceiptTests {
    enum Scenario: CaseIterable, Sendable {
        case progress, unchanged, naturalTick, missing, timeout, wrongHandle, wrongWindow,
             wrongFrame, wrongDomain, overshoot, refusal, unconfirmed, missingSecondRead, secondInputRefusal,
             tooSmall, tooFar, noOp, unsupported, missingScope, expiredAcceptance,
             explicitSecondsClock, conflictingClockUnits, conflictingClockPosition
        var usesExplicitClock: Bool { [.explicitSecondsClock, .conflictingClockUnits, .conflictingClockPosition].contains(self) }
        var successful: Bool { self == .progress || self == .explicitSecondsClock }
        var goal: Int {
            switch self {
            case .tooSmall: 63
            case .tooFar: 130
            case .noOp: 60
            case .conflictingClockUnits, .conflictingClockPosition: 10
            default: 70
            }
        }
        var attempts: Int {
            switch self {
            case .progress, .explicitSecondsClock, .missingSecondRead, .secondInputRefusal: 2
            case .tooSmall, .tooFar, .noOp, .unsupported, .missingScope, .conflictingClockUnits, .conflictingClockPosition: 0
            default: 1
            }
        }
        var uncertain: Bool { attempts > 0 && !successful && self != .refusal }
    }

    private actor Reader: WindowBoundMediaSliderReader {
        let base: FakeAccessibilityReader
        let bar: ScreenElement
        let cover: ScreenElement
        let scenario: Scenario
        var current = 60.0
        var targets: [Double] = []
        init(page: AccessibilitySnapshot, bar: ScreenElement, cover: ScreenElement, scenario: Scenario) {
            base = FakeAccessibilityReader(snapshots: [page], frontmost: page.app)
            self.bar = bar; self.cover = cover; self.scenario = scenario
        }
        func frontmostApplication() async throws -> AppRef? { try await base.frontmostApplication() }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot { try await base.snapshot(query) }
        func element(at point: Point) async throws -> ScreenElement? { cover }
        func element(at point: Point, in app: AppRef) async throws -> ScreenElement? { cover }
        func pin(_ approved: ScreenElement) async throws -> ScreenElement { try await base.pin(approved) }
        func pin(_ approved: ScreenElement, at point: Point) async throws -> ScreenElement { throw ApprovedElementError.covered(approved.id) }
        func focusedElementNow(in app: AppRef) async throws -> ScreenElement? { try await base.focusedElementNow(in: app) }
        func perform(_ actionName: String, on element: ElementID) async throws { Issue.record("Generic UIA action must not run") }
        func setValue(_ value: String, on element: ElementID) async throws { Issue.record("Generic setter must not run") }
        func focus(_ element: ElementID) async throws { Issue.record("Focus fallback must not run") }
        nonisolated func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { base.changes(for: app) }
        func readBoundMediaSlider(_ slider: ScreenElement, within window: WindowCaptureIdentity,
                                  budget: Duration) async throws -> BoundMediaSliderState? {
            #expect(budget > .zero && budget <= .milliseconds(500))
            #expect(slider.id == bar.id)
            let happened = !targets.isEmpty
            if happened {
                if scenario == .missing || (scenario == .missingSecondRead && targets.count == 2) { return nil }
                if scenario == .timeout { throw LumiereError.timeout }
            }
            let actualWindow = if happened && scenario == .wrongWindow {
                WindowCaptureIdentity(pid: window.pid, token: window.token + 1, frame: window.frame)
            } else { window }
            let actualFrame = if happened && scenario == .wrongFrame {
                Rect(x: 21, y: 100, width: 300, height: 5)
            } else { try #require(bar.frame) }
            return BoundMediaSliderState(sliderID: bar.id, window: actualWindow, frame: actualFrame,
                value: current, minimum: 0, maximum: happened && scenario == .wrongDomain ? 301 : (bar.maxValue ?? 300),
                smallChange: 5, handleGeneration: happened && scenario == .wrongHandle ? 2 : 1)
        }
        func stepBoundMediaSlider(_ slider: ScreenElement, within window: WindowCaptureIdentity,
                                  expected: BoundMediaSliderState, forward: Bool, target: Double,
                                  goal: Double, deadline: ContinuousClock.Instant) async throws {
            #expect(slider.id == bar.id && expected.sliderID == bar.id && expected.window == window)
            #expect(expected.value == current && forward && target == current + 5 && target <= goal)
            #expect(ContinuousClock.now < deadline)
            targets.append(target)
            switch scenario {
            case .refusal: throw AccessibilityActionError.notSent(bar.id, action: "AXIncrement")
            case .secondInputRefusal where targets.count == 2: throw InputDispatchRefusal.noEventsAccepted
            case .unconfirmed: throw AccessibilityActionError.unconfirmed(bar.id, action: "AXIncrement")
            case .unchanged: break
            case .naturalTick: current += 0.25
            case .overshoot: current = target + 2
            case .expiredAcceptance:
                current = target
                try await ContinuousClock().sleep(until: deadline)
            default: current = target
            }
        }
    }

    @Test(arguments: Scenario.allCases)
    func acceptedInputRequiresIndependentSameSliderRead(_ scenario: Scenario) async throws {
        let app = AppRef(bundleID: "test.player", name: "Player", pid: 11)
        var bar = ScreenElement(id: ElementID(rawValue: "media-bar"), role: .slider, rawRole: "AXSlider",
            title: "Botão deslizante de busca", value: "60", frame: Rect(x: 20, y: 100, width: 300, height: 5),
            isEnabled: true, isFocused: true, actions: scenario == .unsupported ? [] : ["AXIncrement", "AXDecrement"], app: app)
        bar.minValue = 0; bar.maxValue = scenario == .conflictingClockUnits ? 60_000 : 300
        switch scenario {
        case .explicitSecondsClock: bar.valueDescription = "1:00 / 5:00"
        case .conflictingClockUnits: bar.valueDescription = "0:00 / 1:00" // raw milliseconds, textual seconds
        case .conflictingClockPosition: bar.valueDescription = "0:00 / 5:00" // raw position 60 contradicts current clock
        default: break
        }
        let cover = ScreenElement(id: ElementID(rawValue: "cover"), role: .button, rawRole: "AXButton",
            title: "Other control", frame: bar.frame, app: app)
        let page = AccessibilitySnapshot(app: app, windowTitle: "Player", elements: [bar, cover],
            capturedAt: .now, focusedElement: bar.id)
        let window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        let reader = Reader(page: page, bar: bar, cover: cover, scenario: scenario), input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [app]),
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        var step = ActionStep(id: UUID(), action: .click(target: .point(Point(x: 90, y: 102)), button: .left, count: 1), origin: .fastPath)
        if scenario.usesExplicitClock {
            // Actual resolver emits +10 presented seconds; the old raw-ms
            // policy could otherwise choose ten backwards 5ms steps.
            step.rationale = ScreenIntentResolver.seekRationale(for: .skip(seconds: 10), on: page)
            #expect(ScreenIntentResolver.barGoal(of: step.rationale) == scenario.goal)
        } else {
            step.rationale = "lumiere.seek \(scenario.goal)"
        }
        let root = scenario == .missingScope ? nil : ElementID(rawValue: "root")
        let result = await ActionWindowContext.$current.withValue(ActionWindowEvidence(identity: window, rootElement: root)) {
            await executor.executeStep(step, approvedTarget: bar, approvedDropTarget: nil, approvedApplication: app)
        }
        #expect(await reader.targets == Array([65.0, 70.0].prefix(scenario.attempts)))
        #expect(input.recordedPrimitives().isEmpty)
        #expect((result.outcome == .success) == scenario.successful)
        #expect(result.effectApplied == (scenario.uncertain || scenario.successful))
        #expect(result.journalEffect == (scenario.uncertain ? nil : scenario.successful))
        if !scenario.successful { #expect(result.interruptSource == .safety) }
        if scenario == .secondInputRefusal { #expect(result.nativeInputReceipt == .effectUnconfirmed) }
    }

    @Test func explicitClockOverflowRefusesRatherThanTrappingOrGuessing() {
        let maxHours = Int.max / 3600
        let product = maxHours * 3600
        let adjacent = ScreenIntentResolver.timePair("\(maxHours) hours of \(Int.max) seconds")
        #expect(adjacent?.current == product && adjacent?.total == Int.max)
        #expect(ScreenIntentResolver.timePair("\(maxHours + 1) hours of \(Int.max) seconds") == nil)
        #expect(ScreenIntentResolver.timePair("\(Int.max) seconds and 1 second of \(Int.max) seconds") == nil)
        let ordinary = ScreenIntentResolver.timePair("one minute and two seconds of five minutes")
        #expect(ordinary?.current == 62 && ordinary?.total == 300)
    }

    @Test func backwardProofNeverUsesInverseOrOvershootsRawGoal() {
        let window = WindowCaptureIdentity(pid: 11, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        func state(_ value: Double) -> BoundMediaSliderState {
            BoundMediaSliderState(sliderID: ElementID(rawValue: "bar"), window: window,
                frame: Rect(x: 20, y: 100, width: 300, height: 5), value: value,
                minimum: 0, maximum: 300, smallChange: 5, handleGeneration: 1)
        }
        let before = state(60)
        #expect(BoundMediaProgressPolicy.reachable(before, goal: 50, forward: false, limit: 2))
        #expect(!BoundMediaProgressPolicy.reachable(before, goal: 57, forward: false, limit: 12))
        #expect(BoundMediaProgressPolicy.nextTarget(from: before, goal: 50, forward: false) == 55)
        #expect(BoundMediaProgressPolicy.observe(before, state(55.25), target: 55, forward: false, elapsed: .milliseconds(100)) == .confirmed)
        #expect(BoundMediaProgressPolicy.observe(before, state(54.5), target: 55, forward: false, elapsed: .milliseconds(100)) == .invalid)
        #expect(BoundMediaProgressPolicy.observe(before, state(60.25), target: 55, forward: false, elapsed: .milliseconds(100)) == .waiting)
        #expect(BoundMediaProgressPolicy.observe(before, state(55), target: 55, forward: false, elapsed: .milliseconds(500)) == .invalid)
    }
}
