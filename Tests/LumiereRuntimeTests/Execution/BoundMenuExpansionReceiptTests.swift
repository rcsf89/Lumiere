import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("R12 scoped explicit menu expansion")
struct BoundMenuExpansionReceiptTests {
    private enum Behavior: CaseIterable, Sendable {
        case change, noOp, unsupported, partial, denied, uncertain, unchanged, recycledParent, replacedRoot
        case lostNoOp, ambiguousToggle, missingRoot, wrongRole, menuContainer, unnamed, disabled
        case incorrectNoOpReceipt, incorrectChangedReceipt, invalidGeneration
    }
    private actor Reader: AccessibilityReader, WindowBoundMenuExpanding {
        nonisolated let base: FakeAccessibilityReader
        let mode: Behavior, window: WindowCaptureIdentity
        var reads = 0, sends = 0, requests = 0
        init(_ page: AccessibilitySnapshot, _ window: WindowCaptureIdentity, _ mode: Behavior) {
            base = FakeAccessibilityReader(snapshots: [page], frontmost: page.app)
            self.mode = mode; self.window = window
        }
        func setMenuExpansion(_ goal: Bool, of e: ScreenElement, within w: WindowCaptureIdentity,
                              requiring prior: BoundMenuExpansionState?) async -> BoundMenuExpansionOutcome {
            requests += 1
            #expect(e.role == .menuItem && w == window && prior == nil)
            if mode == .incorrectNoOpReceipt { return .already(.init(expanded: !goal, generation: 3, rootGeneration: 7)) }
            if mode == .incorrectChangedReceipt || mode == .invalidGeneration {
                sends += 1
                return .changed(.init(expanded: mode == .invalidGeneration ? goal : !goal,
                                      generation: mode == .invalidGeneration ? 0 : 3, rootGeneration: 7))
            }
            return await BoundMenuExpansionTransaction.run(expanded: goal, allowed: { true },
                read: { await self.read(goal) }, send: { before, wanted in await self.send(before, wanted) })
        }
        func read(_ goal: Bool) -> BoundMenuExpansionState? {
            reads += 1
            if mode == .unsupported || mode == .partial || (mode == .lostNoOp && reads > 1) { return nil }
            let on = reads == 1 ? ([.noOp, .lostNoOp].contains(mode) ? goal : !goal) : mode == .unchanged ? !goal : goal
            return .init(expanded: on, generation: (reads > 1 && mode == .recycledParent) ? 5 : 3,
                         rootGeneration: (reads > 1 && mode == .replacedRoot) ? 8 : 7)
        }
        func send(_ before: BoundMenuExpansionState, _ goal: Bool) -> BoundMenuExpansionTransaction.Dispatch {
            #expect(before.generation == 3 && before.rootGeneration == 7 && before.expanded != goal)
            if mode == .denied { return .notSent }
            sends += 1
            return mode == .uncertain ? .uncertain : .accepted
        }
        func frontmostApplication() async throws -> AppRef? { try await base.frontmostApplication() }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot { try await base.snapshot(query) }
        func element(at point: Point) async throws -> ScreenElement? { try await base.element(at: point) }
        func element(at point: Point, in app: AppRef) async throws -> ScreenElement? {
            let item = try await base.element(at: point); return item?.app?.pid == app.pid ? item : nil
        }
        func pin(_ approved: ScreenElement) async throws -> ScreenElement { try await base.pin(approved) }
        func perform(_ actionName: String, on element: ElementID) async throws { try await base.perform(actionName, on: element) }
        func setValue(_ value: String, on element: ElementID) async throws { try await base.setValue(value, on: element) }
        func focus(_ element: ElementID) async throws { try await base.focus(element) }
        nonisolated func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { base.changes(for: app) }
    }

    @Test(arguments: Behavior.allCases, [false, true])
    private func onlyExplicitObservedTransitionsCount(_ mode: Behavior, _ expand: Bool) async throws {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 11)
        let id = ElementID(rawValue: "menu")
        let role: ElementRole = mode == .wrongRole ? .row : mode == .menuContainer ? .menu : .menuItem
        let element = ScreenElement(id: id, role: role, rawRole: mode == .wrongRole ? "AXRow" : mode == .menuContainer ? "AXMenu" : "AXMenuItem",
            title: mode == .unnamed ? nil : "Test menu", frame: Rect(x: 10, y: 10, width: 100, height: 25), isEnabled: mode != .disabled, actions: ["AXExpand", "AXCollapse", "expandcollapse"], app: app)
        let page = AccessibilitySnapshot(app: app, windowTitle: "Fixture", elements: [element], capturedAt: .now)
        let window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        let scope = ActionWindowEvidence(identity: window, rootElement: mode == .missingRoot ? nil : .init(rawValue: "root"))
        let reader = Reader(page, window, mode), input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [app]),
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        let action: Action = .performElementAction(id, name: mode == .ambiguousToggle ? "expandcollapse" : (expand ? "AXExpand" : "AXCollapse"))
        let result = await ActionWindowContext.$current.withValue(scope) {
            await executor.executeStep(ActionStep(id: UUID(), action: action, origin: .planner),
                approvedTarget: element, approvedDropTarget: nil, approvedApplication: app)
        }
        let noRequest = [.ambiguousToggle, .missingRoot, .wrongRole, .menuContainer, .unnamed, .disabled].contains(mode)
        let sent = [.change, .uncertain, .unchanged, .recycledParent, .replacedRoot, .incorrectChangedReceipt, .invalidGeneration].contains(mode)
        #expect(await reader.requests == (noRequest ? 0 : 1))
        #expect(await reader.sends == (sent ? 1 : 0))
        #expect(input.recordedPrimitives().isEmpty && reader.base.recordedActions().isEmpty)
        #expect((result.outcome == .success) == [.change, .noOp].contains(mode))
        #expect(result.menuExpansionAlreadySatisfied == (mode == .noOp ? expand : nil))
        #expect(result.journalEffect == (mode == .change ? true : sent ? nil : false))
        let journal = ActionJournal(retainsUndo: false)
        _ = await journal.record(result)
        let summary = await journal.minimizedSummary()
        #expect(summary.reportedEffects == (mode == .change ? 1 : 0))
        #expect(summary.unverifiedEffects == (sent && mode != .change ? 1 : 0))
    }
}
