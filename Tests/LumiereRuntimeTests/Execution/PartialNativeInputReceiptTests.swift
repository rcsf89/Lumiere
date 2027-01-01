import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Terminal partial native input")
struct PartialNativeInputReceiptTests {
    private enum Route: CaseIterable, Equatable, Sendable { case click, scroll, shortcut, typing }
    private enum Disposition: CaseIterable, Equatable, Sendable { case partial, refused }

    private actor Input: InputDriver {
        let disposition: Disposition
        let drag: Bool
        var attempted: [InputPrimitive] = []
        var releases = 0
        init(_ disposition: Disposition, drag: Bool = false) { self.disposition = disposition; self.drag = drag }
        nonisolated var userActivity: AsyncStream<UserInputEvent> { AsyncStream { $0.finish() } }
        func execute(_ primitive: InputPrimitive) async throws {
            attempted.append(primitive)
            if drag && attempted.count <= 2 { return } // known move + known mouse-down
            if case .typeText = primitive {
                switch disposition {
                case .partial: throw TextInsertionError.effectUnconfirmed
                case .refused: throw TextInsertionError.inputRefused
                }
            }
            switch disposition {
            case .partial: throw InputDispatchUncertainty.effectUnconfirmed
            case .refused: throw InputDispatchRefusal.noEventsAccepted
            }
        }
        func cancelDrag(button: MouseButton, origin: Point) async -> Bool { releases += 1; return true }
    }

    private struct Fixture {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 11)
        let area: ScreenElement
        let destination: ScreenElement
        let field: ScreenElement
        let window: WindowCaptureIdentity
        let page: AccessibilitySnapshot

        init() {
            area = ScreenElement(id: ElementID(rawValue: "area"), role: .group, rawRole: "AXGroup",
                title: "Test canvas", frame: Rect(x: 10, y: 10, width: 100, height: 25),
                isEnabled: true, actions: [], app: app)
            destination = ScreenElement(id: ElementID(rawValue: "drop"), role: .group, rawRole: "AXGroup",
                title: "Drop canvas", frame: Rect(x: 150, y: 10, width: 100, height: 25),
                isEnabled: true, actions: [], app: app)
            field = ScreenElement(id: ElementID(rawValue: "field"), role: .textField, rawRole: "AXTextField",
                title: "Test field", value: "", frame: Rect(x: 10, y: 50, width: 100, height: 25),
                isEnabled: true, isFocused: true, app: app)
            window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
            page = AccessibilitySnapshot(app: app, windowTitle: "Fixture", elements: [area, destination, field],
                capturedAt: .now, focusedElement: field.id)
        }
    }

    @Test(arguments: Route.allCases, Disposition.allCases)
    private func completeOrPartialNativeEventReceiptNeverReplans(_ route: Route, _ disposition: Disposition) async throws {
        let fixture = Fixture(), input = Input(disposition)
        let reader = FakeAccessibilityReader(snapshots: [fixture.page], frontmost: fixture.app)
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [fixture.app]),
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        let action: Action
        let target: ScreenElement
        switch route {
        case .click: action = .click(target: .element(fixture.area.id), button: .left, count: 2); target = fixture.area
        case .scroll: action = .scroll(target: .element(fixture.area.id), dx: 0, dy: -240); target = fixture.area
        case .shortcut: action = .press(try KeyCombo(key: "w", modifiers: [.command])); target = fixture.field
        case .typing: action = .typeText(text: "synthetic input", into: .focused); target = fixture.field
        }
        let result = await ActionWindowContext.$current.withValue(ActionWindowEvidence(identity: fixture.window, rootElement: nil)) {
            await executor.executeStep(ActionStep(id: UUID(), action: action, origin: .planner),
                approvedTarget: target, approvedDropTarget: nil, approvedApplication: fixture.app)
        }
        #expect(await input.attempted.count == 1)
        #expect(await input.releases == 0)
        #expect(result.outcome != .success)
        #expect(result.interruptSource == .safety)
        let receipt: NativeInputReceiptStatus? = if disposition == .partial {
            .effectUnconfirmed
        } else if route == .typing {
            nil // existing text pre-dispatch refusal contract
        } else {
            .noEventsAccepted
        }
        #expect(result.nativeInputReceipt == receipt)
        #expect(result.effectApplied == (disposition == .partial))
        #expect(result.journalEffect == (disposition == .partial ? nil : false))
        let journal = ActionJournal(retainsUndo: false)
        _ = await journal.record(result)
        let summary = await journal.minimizedSummary()
        #expect(summary.reportedEffects == 0)
        #expect(summary.unverifiedEffects == (disposition == .partial ? 1 : 0))
    }

    @Test func failedRemainderOfKnownDragUsesOnlyExistingReleaseCleanup() async throws {
        let fixture = Fixture(), input = Input(.refused, drag: true)
        let reader = FakeAccessibilityReader(snapshots: [fixture.page], frontmost: fixture.app)
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [fixture.app]),
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        let start = try #require(fixture.area.frame).center
        let end = try #require(fixture.destination.frame).center
        let action = Action.drag(from: start, to: end)
        let result = await ActionWindowContext.$current.withValue(ActionWindowEvidence(identity: fixture.window, rootElement: nil)) {
            await executor.executeStep(ActionStep(id: UUID(), action: action, origin: .planner),
                approvedTarget: fixture.area, approvedDropTarget: fixture.destination, approvedApplication: fixture.app)
        }
        let attempts = await input.attempted
        #expect(attempts.count == 3)
        #expect(attempts.prefix(2) == [.moveMouse(to: start), .mouseDown(button: .left, at: start)])
        #expect(await input.releases == 1)
        #expect(result.interruptSource == .safety && result.nativeInputReceipt == .effectUnconfirmed)
        #expect(result.journalEffect == nil)
    }

    private final class CoveredBar: AccessibilityReader, @unchecked Sendable {
        let base: FakeAccessibilityReader
        let bar: ScreenElement
        let cover: ScreenElement
        init(page: AccessibilitySnapshot, bar: ScreenElement, cover: ScreenElement) {
            base = FakeAccessibilityReader(snapshots: [page], frontmost: page.app)
            self.bar = bar; self.cover = cover
        }
        func frontmostApplication() async throws -> AppRef? { try await base.frontmostApplication() }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot { try await base.snapshot(query) }
        func element(at point: Point) async throws -> ScreenElement? { cover }
        func element(at point: Point, in app: AppRef) async throws -> ScreenElement? { cover }
        func pin(_ approved: ScreenElement) async throws -> ScreenElement { try await base.pin(approved) }
        func pin(_ approved: ScreenElement, at point: Point) async throws -> ScreenElement { throw ApprovedElementError.covered(approved.id) }
        func focusedElementNow(in app: AppRef) async throws -> ScreenElement? { try await base.focusedElementNow(in: app) }
        func perform(_ actionName: String, on element: ElementID) async throws { try await base.perform(actionName, on: element) }
        func setValue(_ value: String, on element: ElementID) async throws { try await base.setValue(value, on: element) }
        func focus(_ element: ElementID) async throws { try await base.focus(element) }
        nonisolated func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { base.changes(for: app) }
    }

    @Test func initialMediaArrowUncertaintyDoesNotBecomeAFalseNotSentFailure() async throws {
        let fixture = Fixture(), input = Input(.partial)
        let bar = ScreenElement(id: ElementID(rawValue: "media-bar"), role: .slider, rawRole: "AXSlider",
            label: "Botão deslizante de busca", value: "60", frame: Rect(x: 20, y: 100, width: 300, height: 5),
            isEnabled: true, isFocused: true, app: fixture.app)
        var numericBar = bar
        numericBar.minValue = 0
        numericBar.maxValue = 300
        let cover = ScreenElement(id: ElementID(rawValue: "cover"), role: .button, rawRole: "AXButton",
            title: "Other control", frame: bar.frame, app: fixture.app)
        let page = AccessibilitySnapshot(app: fixture.app, windowTitle: "Player", elements: [numericBar, cover],
            capturedAt: .now, focusedElement: numericBar.id)
        let reader = CoveredBar(page: page, bar: numericBar, cover: cover)
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [fixture.app]),
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        var step = ActionStep(id: UUID(), action: .click(target: .point(Point(x: 90, y: 102)), button: .left, count: 1), origin: .fastPath)
        step.rationale = ScreenIntentResolver.seekRationale(for: .skip(seconds: 10), on: page)
        #expect(ScreenIntentResolver.barGoal(of: step.rationale) == 70)
        // Legacy unbound route still classifies partial arrows honestly. The
        // WindowBoundMediaSliderReader route never guesses an arrow step.
        let result = await executor.executeStep(step, approvedTarget: numericBar,
            approvedDropTarget: nil, approvedApplication: fixture.app)
        #expect(await input.attempted == [.press(try KeyCombo(key: "right"))])
        #expect(result.interruptSource == .safety && result.nativeInputReceipt == .effectUnconfirmed)
        #expect(result.journalEffect == nil)
    }
}
