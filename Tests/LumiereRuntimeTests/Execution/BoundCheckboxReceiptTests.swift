import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Window-bound typed checkbox receipts")
struct BoundCheckboxReceiptTests {
    private enum Result: String, CaseIterable, Sendable {
        case success, successFromOn, beforeUnknown, zeroGeneration, refusedAtDispatch, ambiguousDispatch
        case afterUnknown, unchanged, replacedHandle, readThrows, unexpectedlyUnsupported
        case afterIdentityLost, afterRoleChanged, afterPositionChanged, afterTimeout, afterRevoked

        var needsPostProof: Bool {
            ![.beforeUnknown, .zeroGeneration, .refusedAtDispatch, .ambiguousDispatch, .unexpectedlyUnsupported].contains(self)
        }
        var startsOn: Bool { self == .successFromOn }
    }

    private actor Reader: WindowBoundCheckboxReader {
        nonisolated let base: FakeAccessibilityReader
        let response: Result, expectedWindow: WindowCaptureIdentity
        var reads = 0, dispatches = 0, proofs = 0
        init(page: AccessibilitySnapshot, response: Result, window: WindowCaptureIdentity) {
            self.base = FakeAccessibilityReader(snapshots: [page], frontmost: page.app)
            self.response = response
            expectedWindow = window
        }
        func checkboxState(_ element: ScreenElement, within window: WindowCaptureIdentity) async throws -> BoundCheckboxState? {
            #expect(window == expectedWindow && element.role == .checkbox)
            reads += 1
            if reads == 1 {
                if response == .beforeUnknown { return nil }
                return .init(isOn: response.startsOn, handleGeneration: response == .zeroGeneration ? 0 : 17)
            }
            Issue.record("Post-toggle proof must not use a plain binary-state read")
            return nil
        }
        func confirmBoundCheckboxEffect(_ element: ScreenElement, within window: WindowCaptureIdentity,
                                         before: BoundCheckboxState) async throws -> Bool {
            #expect(window == expectedWindow && before == .init(isOn: response.startsOn, handleGeneration: 17))
            #expect(dispatches == 1)
            proofs += 1
            var recycled = element
            switch response {
            case .success, .successFromOn: return true
            // The opposite toggle bit and retained generation may agree, but
            // the logical target now denotes a different control.
            case .afterIdentityLost: recycled.title = "Different checkbox"
            case .afterRoleChanged: recycled.rawRole = "AXRadioButton"; recycled.role = .radio
            case .afterPositionChanged: recycled.frame = Rect(x: 300, y: 300, width: 100, height: 25)
            case .afterUnknown, .unchanged, .replacedHandle: return false
            case .readThrows: throw InputDispatchRefusal.windowChanged
            case .afterTimeout: throw LumiereError.timeout
            case .afterRevoked: throw CancellationError()
            default:
                Issue.record("Post-toggle proof requested without an admitted mutation")
                return false
            }
            return ElementIdentity.mismatch(approved: element, live: recycled) == nil
        }
        func toggleCheckbox(_ element: ScreenElement, within window: WindowCaptureIdentity, expected: BoundCheckboxState) async throws {
            #expect(window == expectedWindow && expected == .init(isOn: response.startsOn, handleGeneration: 17))
            dispatches += 1
            if response == .refusedAtDispatch { throw AccessibilityActionError.notSent(element.id, action: "AXToggle") }
            if response == .ambiguousDispatch { throw AccessibilityActionError.unconfirmed(element.id, action: "AXToggle") }
            if response == .unexpectedlyUnsupported { throw LumiereError.unsupported("Synthetic post-admission failure") }
        }
        func frontmostApplication() async throws -> AppRef? { try await base.frontmostApplication() }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot { try await base.snapshot(query) }
        func element(at point: Point) async throws -> ScreenElement? { try await base.element(at: point) }
        func element(at point: Point, in app: AppRef) async throws -> ScreenElement? {
            let item = try await base.element(at: point)
            return item?.app?.pid == app.pid ? item : nil
        }
        func pin(_ approved: ScreenElement) async throws -> ScreenElement { try await base.pin(approved) }
        func perform(_ actionName: String, on element: ElementID) async throws { try await base.perform(actionName, on: element) }
        func setValue(_ value: String, on element: ElementID) async throws { try await base.setValue(value, on: element) }
        func focus(_ element: ElementID) async throws { try await base.focus(element) }
        nonisolated func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { base.changes(for: app) }
    }

    @Test(arguments: Result.allCases, [false, true])
    private func onlyThePinnedBinaryTransitionCounts(_ outcome: Result, explicit: Bool) async throws {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 11)
        let id = ElementID(rawValue: "checkbox")
        // The generic value and selected flag deliberately disagree with the typed before-state.
        let checkbox = ScreenElement(id: id, role: .checkbox, rawRole: "AXCheckBox", title: "Test option",
            value: "1", frame: Rect(x: 10, y: 10, width: 100, height: 25), isSelected: true,
            actions: ["AXPress", "AXToggle"], app: app)
        let page = AccessibilitySnapshot(app: app, windowTitle: "Fixture", elements: [checkbox], capturedAt: .now)
        let window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        let scope = ActionWindowEvidence(identity: window, rootElement: nil)
        let reader = Reader(page: page, response: outcome, window: window), input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [app]),
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        let action: Action = explicit ? .performElementAction(id, name: "AXToggle") : .click(target: .element(id), button: .left, count: 1)
        let result = await ActionWindowContext.$current.withValue(scope) {
            await executor.executeStep(ActionStep(id: UUID(), action: action, origin: .planner),
                approvedTarget: checkbox, approvedDropTarget: nil, approvedApplication: app)
        }
        let noDispatch = outcome == .beforeUnknown || outcome == .zeroGeneration
        let sent = !noDispatch && outcome != .refusedAtDispatch
        let confirmed = outcome == .success || outcome == .successFromOn
        #expect(await reader.dispatches == (noDispatch ? 0 : 1))
        #expect(await reader.reads == 1)
        #expect(await reader.proofs == (outcome.needsPostProof ? 1 : 0))
        #expect(reader.base.recordedActions().isEmpty)
        #expect(input.recordedPrimitives().isEmpty)
        #expect((result.outcome == .success) == confirmed)
        #expect(result.journalEffect == (confirmed ? true : sent ? nil : false))
        #expect(result.interruptSource == (confirmed ? nil : .safety))
        let journal = ActionJournal(retainsUndo: false)
        _ = await journal.record(result)
        let summary = await journal.minimizedSummary()
        #expect(summary.reportedEffects == (confirmed ? 1 : 0))
        #expect(summary.unverifiedEffects == (sent && !confirmed ? 1 : 0))
    }
}
