import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Window-bound typed selection receipts")
struct BoundSelectionReceiptTests {
    private enum Route: Sendable, Equatable, CaseIterable { case rowClick, explicit, tabClick, explicitCell }
    private enum Response: Sendable, Equatable, CaseIterable {
        case confirmed, alreadySelected, alreadySelectedIdentityLost, alreadySelectedReplacedHandle,
             alreadySelectedReplacedType, alreadySelectedNoLongerSelected, alreadySelectedRevoked,
             alreadySelectedTimeout, beforeUnknown, beforeTimeout, unsupported,
             refusedAtDispatch, ambiguousDispatch, lateUnsupported,
             afterUnknown, afterIdentityLost, afterTimeout, afterRevoked, unchanged, replacedHandle, replacedType, lostWindow

        var postDispatchProof: Bool {
            [.confirmed, .afterUnknown, .afterIdentityLost, .afterTimeout, .afterRevoked,
             .unchanged, .replacedHandle, .replacedType, .lostWindow].contains(self)
        }

        var startsSelected: Bool {
            [.alreadySelected, .alreadySelectedIdentityLost, .alreadySelectedReplacedHandle,
             .alreadySelectedReplacedType, .alreadySelectedNoLongerSelected, .alreadySelectedRevoked,
             .alreadySelectedTimeout].contains(self)
        }
    }

    private actor Reader: WindowBoundSelectionReader {
        nonisolated let base: FakeAccessibilityReader
        let expectedWindow: WindowCaptureIdentity
        let response: Response
        var reads = 0, dispatches = 0, confirmations = 0

        init(page: AccessibilitySnapshot, response: Response, window: WindowCaptureIdentity) {
            self.base = FakeAccessibilityReader(snapshots: [page], frontmost: page.app)
            self.response = response; expectedWindow = window
        }
        func selectionState(_ item: ScreenElement, within window: WindowCaptureIdentity) async throws -> BoundSelectionReading {
            #expect(window == expectedWindow && [.row, .tab, .cell].contains(item.role))
            reads += 1
            if reads == 1 {
                switch response {
                case .beforeUnknown: return .unavailable
                case .beforeTimeout: throw LumiereError.timeout
                case .unsupported: return .explicitlyUnsupported
                default: return .known(.init(selected: response.startsSelected, handleGeneration: 7, nativeType: 15))
                }
            }
            Issue.record("Post-dispatch proof must not use a plain selected-bit read")
            return .unavailable
        }
        func confirmBoundSelectedItem(_ item: ScreenElement, within window: WindowCaptureIdentity, expected: BoundSelectionState) async throws -> Bool {
            #expect(window == expectedWindow && expected == .init(selected: true, handleGeneration: 7, nativeType: 15))
            confirmations += 1
            switch response {
            case .alreadySelectedIdentityLost, .afterIdentityLost:
                // The selected bit and native generation/type may still agree,
                // but the same retained logical item now names other content.
                var recycled = item
                if item.role == .cell { recycled.value = "B" } else { recycled.title = "Other item" }
                return ElementIdentity.mismatch(approved: item, live: recycled) == nil
            case .alreadySelectedReplacedHandle, .alreadySelectedReplacedType, .alreadySelectedNoLongerSelected,
                 .afterUnknown, .unchanged, .replacedHandle, .replacedType:
                return false
            case .alreadySelectedRevoked, .afterRevoked: throw CancellationError()
            case .alreadySelectedTimeout, .afterTimeout: throw LumiereError.timeout
            case .lostWindow: throw InputDispatchRefusal.windowChanged
            case .alreadySelected, .confirmed: return true
            default:
                Issue.record("Proof unexpectedly requested without a positive selected-state candidate")
                return false
            }
        }
        func selectBoundItem(_ item: ScreenElement, within window: WindowCaptureIdentity, expected: BoundSelectionState) async throws {
            #expect(window == expectedWindow && expected == .init(selected: false, handleGeneration: 7, nativeType: 15))
            dispatches += 1
            switch response {
            case .refusedAtDispatch: throw AccessibilityActionError.notSent(item.id, action: "AXSelect")
            case .ambiguousDispatch: throw AccessibilityActionError.unconfirmed(item.id, action: "AXSelect")
            case .lateUnsupported: throw LumiereError.unsupported("Synthetic post-admission failure")
            default: return
            }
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

    @Test(arguments: Response.allCases, Route.allCases)
    private func selectionReceipt(_ response: Response, _ route: Route) async {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 11)
        let id = ElementID(rawValue: "item")
        let role: ElementRole = route == .tabClick ? .tab : route == .explicitCell ? .cell : .row
        let frame = Rect(x: 10, y: 10, width: 100, height: 25)
        let item = ScreenElement(id: id, role: role, rawRole: role == .tab ? "AXRadioButton" : role == .cell ? "AXCell" : "AXRow",
            title: role == .cell ? nil : "Test item", value: role == .cell ? "A" : nil,
            frame: frame, isSelected: true, actions: route == .tabClick ? ["AXPress", "AXSelect"] : [], app: app)
        let page = AccessibilitySnapshot(app: app, windowTitle: "Fixture", elements: [item], capturedAt: .now)
        let window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        let scope = ActionWindowEvidence(identity: window, rootElement: nil)
        let reader = Reader(page: page, response: response, window: window), input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [app]),
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        let action: Action = route == .explicit || route == .explicitCell ? .performElementAction(id, name: "AXSelect") : .click(target: .element(id), button: .left, count: 1)
        let result = await ActionWindowContext.$current.withValue(scope) {
            await executor.executeStep(ActionStep(id: UUID(), action: action, origin: .planner),
                approvedTarget: item, approvedDropTarget: nil, approvedApplication: app)
        }
        let noAttempt = response.startsSelected || [.beforeUnknown, .beforeTimeout, .unsupported].contains(response)
        let fallback = response == .unsupported && route == .rowClick
        let sent = (!noAttempt && response != .refusedAtDispatch) || fallback
        let confirmed = response == .confirmed, already = response == .alreadySelected
        #expect(await reader.dispatches == (noAttempt ? 0 : 1))
        #expect(await reader.reads == 1)
        #expect(await reader.confirmations == (response.startsSelected || response.postDispatchProof ? 1 : 0))
        #expect(reader.base.recordedActions().isEmpty)
        #expect(input.recordedPrimitives() == (fallback ? [.click(button: .left, at: frame.center, count: 1)] : []))
        #expect((result.outcome == .success) == (confirmed || already))
        #expect(result.goalAlreadySatisfied == already)
        #expect(result.journalEffect == (confirmed ? true : sent ? nil : false))
        #expect(result.interruptSource == ((confirmed || already) ? nil : .safety))
        let journal = ActionJournal(retainsUndo: false)
        _ = await journal.record(result)
        let summary = await journal.minimizedSummary()
        #expect(summary.reportedEffects == (confirmed ? 1 : 0))
        #expect(summary.unverifiedEffects == (sent && !confirmed ? 1 : 0))
    }
}
