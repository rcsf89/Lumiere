import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime

@Suite("Verified native window action ownership")
struct VerifiedActionWindowScopeTests {
    private let appA = AppRef(bundleID: "example.a", name: "A", pid: 10)
    private let appB = AppRef(bundleID: "example.b", name: "B", pid: 22)
    private let rect = Rect(x: 0, y: 0, width: 800, height: 600)

    private func snapshot(_ app: AppRef, token: Int, frame: Rect? = nil, identified: Bool = true) -> AccessibilitySnapshot {
        var tree = AccessibilitySnapshot(app: app, elements: [], capturedAt: Date())
        if identified { tree.windowCaptureIdentity = WindowCaptureIdentity(pid: app.pid, token: token, frame: frame ?? rect) }
        return tree
    }

    private func step(_ action: Action, origin: ActionOrigin = .planner) -> ActionStep {
        ActionStep(id: UUID(), action: action, origin: origin)
    }

    @Test("An observed window can move between steps, but a second window of the same process is not implicitly adopted")
    func sameWindowAcrossSteps() throws {
        var scope = VerifiedActionWindowScope()
        let click = step(.click(target: .point(Point(x: 20, y: 20)), button: .left, count: 1))
        let original = try scope.authorize(click, snapshot: snapshot(appA, token: 101), focusedApplication: appA,
                                           target: nil, dropTarget: nil, explicitNavigation: false)
        #expect(original?.identity.token == 101)
        let moved = Rect(x: 40, y: 30, width: 800, height: 600)
        #expect(try scope.authorize(click, snapshot: snapshot(appA, token: 101, frame: moved), focusedApplication: appA,
                                    target: nil, dropTarget: nil, explicitNavigation: false)?.identity.frame == moved)
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try scope.authorize(click, snapshot: snapshot(appA, token: 102), focusedApplication: appA,
                                target: nil, dropTarget: nil, explicitNavigation: false)
        }
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try scope.authorize(click, snapshot: snapshot(appB, token: 103), focusedApplication: appB,
                                target: nil, dropTarget: nil, explicitNavigation: false)
        }
    }

    @Test("A synthesized or contradictory foreground snapshot cannot authorize a visual action")
    func noProof() {
        let move = step(.moveMouse(to: Point(x: 8, y: 8)))
        var scope = VerifiedActionWindowScope()
        for tree in [nil, snapshot(appA, token: 101, identified: false)] {
            #expect(throws: InputDispatchRefusal.windowChanged) {
                try scope.authorize(move, snapshot: tree, focusedApplication: appA,
                                    target: nil, dropTarget: nil, explicitNavigation: false)
            }
        }
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try scope.authorize(move, snapshot: snapshot(appA, token: 101), focusedApplication: appB,
                                target: nil, dropTarget: nil, explicitNavigation: false)
        }
    }

    @Test("Only an explicit navigation permits adoption of its demonstrated target application")
    func explicitLaunch() throws {
        var scope = VerifiedActionWindowScope()
        let opening = step(.openApplication(name: "B"))
        let move = step(.moveMouse(to: Point(x: 20, y: 20)))
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try scope.authorize(opening, snapshot: nil, focusedApplication: nil,
                                target: nil, dropTarget: nil, explicitNavigation: false)
        }
        #expect(try scope.authorize(opening, snapshot: nil, focusedApplication: nil,
                                    target: nil, dropTarget: nil, explicitNavigation: true) == nil)
        scope.navigationApplied(opening.action, opened: appB, urlApplication: nil)
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try scope.authorize(move, snapshot: snapshot(appA, token: 101), focusedApplication: appA,
                                target: nil, dropTarget: nil, explicitNavigation: false)
        }
        #expect(try scope.authorize(move, snapshot: snapshot(appB, token: 201), focusedApplication: appB,
                                    target: nil, dropTarget: nil, explicitNavigation: false)?.identity.pid == 22)
    }

    @Test("A default URL handler cannot establish ownership of an unknown application")
    func unknownURLDestination() throws {
        var scope = VerifiedActionWindowScope()
        let address = try #require(URL(string: "https://example.invalid"))
        let opening = step(.openURL(address), origin: .fastPath)
        _ = try scope.authorize(opening, snapshot: nil, focusedApplication: nil,
                                target: nil, dropTarget: nil, explicitNavigation: true)
        scope.navigationApplied(opening.action, opened: nil, urlApplication: nil)
        let move = step(.moveMouse(to: Point(x: 20, y: 20)))
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try scope.authorize(move, snapshot: snapshot(appB, token: 201), focusedApplication: appB,
                                target: nil, dropTarget: nil, explicitNavigation: false)
        }
    }

    @Test("Only locally recognized global media keys retain screenless execution")
    func globalHardwareKeys() throws {
        let key = try KeyCombo(key: "volume-up")
        var scope = VerifiedActionWindowScope()
        let local = step(.press(key), origin: .fastPath)
        #expect(!VerifiedActionWindowScope.requiresWindow(local))
        _ = try scope.authorize(local, snapshot: nil, focusedApplication: nil,
                                target: nil, dropTarget: nil, explicitNavigation: false)
        #expect(VerifiedActionWindowScope.requiresWindow(step(.press(key))))
    }

    @Test("Task-local evidence never crosses to an independent detached task")
    func scopedDispatch() async {
        let identity = WindowCaptureIdentity(pid: 10, token: 101, frame: rect)
        let bound = ActionWindowEvidence(identity: identity, rootElement: ElementID(rawValue: "root"))
        #expect(ActionWindowContext.current == nil)
        await ActionWindowContext.$current.withValue(bound) {
            #expect(ActionWindowContext.current?.identity == identity)
            let inherited = await Task { ActionWindowContext.current?.identity }.value
            #expect(inherited == identity)
            let detached = await Task.detached { ActionWindowContext.current == nil }.value
            #expect(detached)
        }
        #expect(ActionWindowContext.current == nil)
    }
}
