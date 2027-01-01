import Foundation

// Inert stand-ins for the portable engine test only. All fixture titles are
// ASCII; localized matching and real HWND/UIA/physical input are NOT tested.
public struct AppRef: Sendable { }
public struct ScreenElement: Sendable { }
public struct WindowCaptureIdentity: Sendable { }
struct WindowsWindowObservation: Equatable, Sendable { let token: Int }
enum ScreenIntentResolver {
    static func normalizedName(_ label: String) -> String { label.lowercased() }
}
struct Item: Equatable, Sendable {
    let id: String
    let title: String
    init(_ id: String, _ title: String) { self.id = id; self.title = title }
}

enum Mode: CaseIterable {
    case visible, closed, alreadyOpen, noMatch, disabled, secured, ambiguous, missingList
    case deniedOpen, uncertainOpen, deniedClose, uncertainClose, deniedReopen, uncertainReopen
    case focusAfterOpen, stopAfterOpen, timeoutAfterOpen, revokeAfterOpen
    case staleID, duplicateReopened, replacedBinding, wrongRoot, zeroWitness, alreadyOpenWrongRoot
    case denyPress, uncertainPress, truncated, lostParent, malformedAlready, malformedChange
}
final class Bar: WindowsCommandMenuBar, @unchecked Sendable {
    typealias Element = Item
    let mode: Mode
    let menu = Item("menu", "File"), item = Item("item", "Command")
    var visible: Bool, openCount = 0, closeCount = 0, invokes = 0, reads = 0, itemReads = 0
    var active = true, timedOut = false, focus = 1, stopped = false
    init(_ m: Mode) { mode = m; visible = [.visible, .noMatch, .disabled, .secured, .ambiguous, .denyPress, .uncertainPress].contains(m) }
    func isAuthorized() -> Bool { active }
    func verifyForegroundWindow() -> WindowsWindowObservation? { .init(token: focus) }
    func topMenus(in window: WindowsWindowObservation) async -> [Item]? { mode == .truncated ? nil : [menu] }
    func directItems(of topMenu: Item, in window: WindowsWindowObservation) async -> [Item]? {
        reads += 1
        if mode == .missingList || (openCount == 2 && mode == .lostParent) { return nil }
        guard visible else { return [] }
        if mode == .noMatch { return [Item("other", "Other")] }
        if mode == .ambiguous || (openCount == 2 && mode == .duplicateReopened) { return [item, Item("other", "command")] }
        if openCount == 2 && mode == .staleID { return [Item("different", "Command")] }
        return [item]
    }
    func canExpand(_ topMenu: Item) -> Bool { true }
    func setExpansion(_ expanded: Bool, of menu: Item, in window: WindowsWindowObservation,
                      requiring prior: BoundMenuExpansionState?) async -> BoundMenuExpansionOutcome {
        let expected = BoundMenuExpansionState(expanded: visible, generation: 3, rootGeneration: 7)
        if let prior { precondition(prior == expected) }
        let after = BoundMenuExpansionState(expanded: expanded, generation: 3, rootGeneration: 7)
        if expanded {
            openCount += 1
            if mode == .malformedAlready { return .already(expected) }
            if mode == .malformedChange { return .changed(expected) }
            if mode == .deniedOpen || (mode == .deniedReopen && openCount == 2) { return .notSent }
            if mode == .uncertainOpen || (mode == .uncertainReopen && openCount == 2) { return .unconfirmed }
            visible = true
            if mode == .alreadyOpen || mode == .alreadyOpenWrongRoot { return .already(after) }
            if mode == .focusAfterOpen { focus = 2 }
            if mode == .revokeAfterOpen { active = false }
            if mode == .stopAfterOpen { stopped = true }
            if mode == .timeoutAfterOpen { timedOut = true }
        } else {
            closeCount += 1
            if mode == .deniedClose { return .notSent }
            if mode == .uncertainClose { return .unconfirmed }
            visible = false
        }
        return .changed(after)
    }
    func binding(of item: Item, under menu: Item, in window: WindowsWindowObservation) async -> WindowsMenuChildBinding? {
        itemReads += 1
        return .init(item: mode == .zeroWitness ? 0 : (mode == .replacedBinding && itemReads > 1 ? 12 : 11),
                     parent: 3, root: (mode == .wrongRoot || mode == .alreadyOpenWrongRoot) ? 99 : 7)
    }
    func sameApprovedItem(_ approved: Item, _ live: Item) -> Bool { approved == live }
    func title(of item: Item) -> String? { item.title }
    func isEnabled(_ item: Item) -> Bool { mode != .disabled }
    func isBlockedControl(_ item: Item) -> Bool { mode == .secured }
    func press(_ item: Item, under menu: Item, in window: WindowsWindowObservation, bound: WindowsMenuChildBinding) async -> WindowsMenuCommand.PressAnswer {
        if mode == .denyPress { return .refused }
        invokes += 1
        return mode == .uncertainPress ? .unclear : .done
    }
}
@main struct Run {
    static func main() async {
        var n = 0
        func expect(_ b: Bool, _ info: String) { precondition(b, info); n += 1 }
        for titles in [[], ["Full screen"]] {
            let outcome = await WindowsMenuCommand().pressMenuItem(titledAnyOf: titles, in: AppRef(), timeout: .milliseconds(300))
            expect(outcome == .blockedBeforeCommand, "router cannot mint named or unnamed command authority")
        }
        for mode in Mode.allCases {
            let b = Bar(mode)
            let result = await WindowsMenuCommand.press(titles: ["Command"], in: b,
                isCancelled: { b.stopped }, isPastDeadline: { b.timedOut })
            switch mode {
            case .closed, .visible, .alreadyOpen: expect(result.result == .pressed, "pressed: \(mode)")
            case .noMatch: expect(result.result == .notPressed, "not pressed: \(mode)")
            case .uncertainOpen,.uncertainClose,.uncertainReopen,.uncertainPress,.malformedChange:
                expect(result.result == .unconfirmed, "uncertain: \(mode)")
            default: expect(result.result == .blockedBeforeCommand, "blocked: \(mode)")
            }
            expect(b.invokes == ([.closed,.alreadyOpen,.visible,.uncertainPress].contains(mode) ? 1 : 0), "invoke count \(mode)")
            expect(b.closeCount <= 1 && b.openCount <= 2, "repeat \(mode)")
            if [.focusAfterOpen,.stopAfterOpen,.timeoutAfterOpen,.revokeAfterOpen,.uncertainOpen,.deniedOpen,.alreadyOpen].contains(mode) {
                expect(b.openCount == 1 && b.closeCount == 0, "unauthorized cleanup \(mode)")
            }
            if mode == .closed { expect(b.openCount == 2 && b.closeCount == 1 && b.reads == 3 && b.itemReads == 2, "closed readback") }
            if mode == .visible { expect(b.openCount == 0 && b.closeCount == 0 && b.itemReads == 2, "visible readback") }
        }
        let t1 = WindowsMenuDispatchTicket()
        expect(t1.pending && !t1.retire() && !t1.pending && !t1.enter() && !t1.retire(), "late worker cannot send")
        let t2 = WindowsMenuDispatchTicket()
        expect(t2.enter() && !t2.enter() && t2.retire() && !t2.enter() && t2.retire(), "possible dispatch must not be replayed")
        print("R12 menu search + lease: \(Mode.allCases.count) modes; \(n) assertions passed")
    }
}
