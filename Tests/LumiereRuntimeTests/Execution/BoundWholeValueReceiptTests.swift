import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Window-bound whole-field ValuePattern receipts")
struct BoundWholeValueReceiptTests {
    private enum Scenario: Sendable, Equatable, CaseIterable {
        case confirmed, alreadyExact, alreadyIdentityLost, alreadyRoleChanged, alreadyPositionChanged, alreadyValueChanged,
             alreadyReplacedHandle, alreadyRevoked, alreadyTimeout, canonicallySameOnly, appendWhole, clearWhole,
             noBaseline, maskedBaseline, secureField, forbiddenValue,
             beforeMismatch, beforeUnavailable, beforeTimeout, changedBeforeDispatch,
             dispatchAmbiguous, lateUnsupported,
             afterMismatch, afterUnavailable, afterTimeout, afterIdentityLost, afterRoleChanged, afterPositionChanged,
             afterRevoked, replacedHandle, replacedType, lostWindow

        var baseline: String? {
            switch self {
            case .noBaseline: nil
            case .maskedBaseline: "••••"
            case .canonicallySameOnly: "\u{00e9}"
            case .alreadyExact, .alreadyIdentityLost, .alreadyRoleChanged, .alreadyPositionChanged, .alreadyValueChanged,
                 .alreadyReplacedHandle, .alreadyRevoked, .alreadyTimeout: "new"
            default: "old"
            }
        }
        var requested: String {
            switch self {
            case .canonicallySameOnly: "e\u{0301}"
            case .clearWhole: ""
            case .forbiddenValue: "new\u{0000}suffix"
            default: "new"
            }
        }
        var whole: String { self == .appendWhole ? "old\n\nnew" : requested }
        var noRead: Bool { [.noBaseline,.maskedBaseline,.secureField,.forbiddenValue].contains(self) }
        var exactBefore: Bool {
            [.alreadyExact,.alreadyIdentityLost,.alreadyRoleChanged,.alreadyPositionChanged,.alreadyValueChanged,
             .alreadyReplacedHandle,.alreadyRevoked,.alreadyTimeout].contains(self)
        }
        var noMutationAttempt: Bool {
            noRead || exactBefore || [.beforeMismatch,.beforeUnavailable,.beforeTimeout].contains(self)
        }
        var confirmedEffect: Bool { [.confirmed,.canonicallySameOnly,.appendWhole,.clearWhole].contains(self) }
        var needsPostProof: Bool {
            !noMutationAttempt && ![.changedBeforeDispatch, .dispatchAmbiguous, .lateUnsupported].contains(self)
        }
    }

    private actor Reader: WindowBoundWholeValueReader {
        nonisolated let base: FakeAccessibilityReader
        let expectedWindow: WindowCaptureIdentity
        let scenario: Scenario
        var reads = 0, dispatches = 0, confirmations = 0

        init(page: AccessibilitySnapshot, scenario: Scenario, window: WindowCaptureIdentity) {
            self.base = FakeAccessibilityReader(snapshots: [page], frontmost: page.app)
            self.scenario = scenario; expectedWindow = window
        }
        func compareWholeValue(_ expected: String, of field: ScreenElement,
                               within window: WindowCaptureIdentity) async throws -> BoundWholeValueComparison? {
            #expect(window == expectedWindow)
            reads += 1
            if reads == 1 {
                #expect(expected.utf16.elementsEqual(scenario.baseline?.utf16 ?? "".utf16))
                switch scenario {
                case .beforeMismatch: return .init(matchesExpected: false, handleGeneration: 7, nativeType: 8)
                case .beforeUnavailable: return nil
                case .beforeTimeout: throw LumiereError.timeout
                default: return .init(matchesExpected: true, handleGeneration: 7, nativeType: 8)
                }
            }
            Issue.record("Post-write proof must not use a plain whole-value comparison")
            return nil
        }
        func confirmBoundWholeValueAlreadySatisfied(_ value: String, of field: ScreenElement, within window: WindowCaptureIdentity,
                                                       expected: BoundWholeValueComparison) async throws -> Bool {
            #expect(window == expectedWindow && expected == .init(matchesExpected: true, handleGeneration: 7, nativeType: 8))
            #expect(value.utf16.elementsEqual(scenario.whole.utf16))
            confirmations += 1
            var recycled = field
            switch scenario {
            case .alreadyExact: return true
            case .alreadyIdentityLost: recycled.title = "Different field"
            case .alreadyRoleChanged: recycled.rawRole = "AXTextArea"; recycled.role = .textArea
            case .alreadyPositionChanged: recycled.frame = Rect(x: 300, y: 300, width: 100, height: 25)
            case .alreadyValueChanged, .alreadyReplacedHandle: return false
            case .alreadyRevoked: throw CancellationError()
            case .alreadyTimeout: throw LumiereError.timeout
            default:
                Issue.record("No-op proof requested for a non-no-op scenario")
                return false
            }
            return ElementIdentity.mismatch(approved: field, live: recycled) == nil
        }
        func confirmBoundWholeValueEffect(_ value: String, of field: ScreenElement, within window: WindowCaptureIdentity,
                                         expected: BoundWholeValueComparison) async throws -> Bool {
            #expect(window == expectedWindow && expected == .init(matchesExpected: true, handleGeneration: 7, nativeType: 8))
            #expect(value.utf16.elementsEqual(scenario.whole.utf16))
            #expect(field.value?.utf16.elementsEqual(scenario.baseline?.utf16 ?? "".utf16) == true)
            confirmations += 1
            var recycled = field
            switch scenario {
            case .confirmed, .canonicallySameOnly, .appendWhole, .clearWhole: return true
            // Desired complete value and retained native generation/type may
            // still match, but the original labelled field now denotes others.
            case .afterIdentityLost: recycled.title = "Different field"
            case .afterRoleChanged: recycled.rawRole = "AXTextArea"; recycled.role = .textArea
            case .afterPositionChanged: recycled.frame = Rect(x: 300, y: 300, width: 100, height: 25)
            case .afterMismatch, .afterUnavailable, .replacedHandle, .replacedType: return false
            case .afterTimeout: throw LumiereError.timeout
            case .afterRevoked: throw CancellationError()
            case .lostWindow: throw InputDispatchRefusal.windowChanged
            default:
                Issue.record("Post-write proof requested without an admitted mutation")
                return false
            }
            return ElementIdentity.mismatch(approved: field, live: recycled) == nil
        }
        func replaceBoundWholeValue(_ value: String, before: String, of field: ScreenElement,
                                    within window: WindowCaptureIdentity, expected: BoundWholeValueComparison) async throws {
            #expect(window == expectedWindow && expected == .init(matchesExpected: true, handleGeneration: 7, nativeType: 8))
            #expect(before.utf16.elementsEqual(scenario.baseline?.utf16 ?? "".utf16))
            #expect(value.utf16.elementsEqual(scenario.whole.utf16))
            dispatches += 1
            switch scenario {
            case .changedBeforeDispatch: throw TextInsertionError.inputRefused
            case .dispatchAmbiguous: throw TextInsertionError.effectUnconfirmed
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

    @Test(arguments: Scenario.allCases)
    private func wholeValueIsObservedBeforeAndAfterOneWrite(_ scenario: Scenario) async {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 11)
        let id = ElementID(rawValue: "field")
        let role: ElementRole = scenario == .appendWhole ? .textArea : .textField
        let field = ScreenElement(id: id, role: role, rawRole: role == .textArea ? "AXTextArea" : "AXTextField",
            title: scenario == .secureField ? "Password" : "Test field", value: scenario.baseline,
            frame: Rect(x: 10, y: 10, width: 100, height: 25), app: app)
        let page = AccessibilitySnapshot(app: app, windowTitle: "Fixture", elements: [field], capturedAt: .now)
        let window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        let scope = ActionWindowEvidence(identity: window, rootElement: nil)
        let reader = Reader(page: page, scenario: scenario, window: window), input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [app]),
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        let action = Action.setValue(id, value: scenario.requested)
        let result = await ActionWindowContext.$current.withValue(scope) {
            await executor.executeStep(ActionStep(id: UUID(), action: action, origin: .planner),
                approvedTarget: field, approvedDropTarget: nil, approvedApplication: app)
        }
        let sent = !scenario.noMutationAttempt && scenario != .changedBeforeDispatch
        let confirmed = scenario.confirmedEffect, already = scenario == .alreadyExact
        #expect(await reader.dispatches == (scenario.noMutationAttempt ? 0 : 1))
        #expect(await reader.confirmations == (scenario.exactBefore || scenario.needsPostProof ? 1 : 0))
        #expect(await reader.reads == (scenario.noRead ? 0 : 1))
        #expect(reader.base.recordedActions().isEmpty)
        #expect(input.recordedPrimitives().isEmpty)
        #expect(result.previousValue == nil && result.writtenField == nil)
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

    @Test func aNumericSliderKeepsItsUnrelatedLegacyPath() async {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 11)
        let id = ElementID(rawValue: "slider")
        let slider = ScreenElement(id: id, role: .slider, rawRole: "AXSlider", value: "30",
            frame: Rect(x: 10, y: 10, width: 100, height: 25), app: app)
        let page = AccessibilitySnapshot(app: app, elements: [slider], capturedAt: .now)
        let window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        let reader = Reader(page: page, scenario: .confirmed, window: window)
        let executor = ActionExecutor(input: FakeInputDriver(), applications: FakeApplicationController(runningApplications: [app]),
            accessibility: reader, clock: RecordingClock())
        let result = await ActionWindowContext.$current.withValue(.init(identity: window, rootElement: nil)) {
            await executor.executeStep(ActionStep(id: UUID(), action: .setValue(id, value: "50"), origin: .planner),
                                        approvedTarget: slider, approvedDropTarget: nil, approvedApplication: app)
        }
        #expect(result.outcome == .success)
        #expect(await reader.dispatches == 0)
        #expect(await reader.reads == 0)
        #expect(reader.base.recordedActions().count == 1)
    }
}
