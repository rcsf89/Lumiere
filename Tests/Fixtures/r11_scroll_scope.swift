import Foundation
import LumiereCore
import LumierePlatform

@main struct Checks {
    static func main() {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 42)
        let windowFrame = Rect(x: 0, y: 0, width: 1200, height: 800)
        let window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: windowFrame)
        func element(_ id: String, _ role: ElementRole, _ rawRole: String, _ frame: Rect,
                     parent: String? = nil, focused: Bool = false) -> ScreenElement {
            .init(id: .init(rawValue: id), role: role, rawRole: rawRole, frame: frame,
                  isFocused: focused, parent: parent.map { .init(rawValue: $0) }, app: app)
        }
        let root = element("root", .window, "AXWindow", windowFrame)
        let pane = element("left", .scrollArea, "AXScrollArea", Rect(x: 0, y: 50, width: 300, height: 750), parent: "root")
        let right = element("right", .scrollArea, "AXScrollArea", Rect(x: 300, y: 50, width: 900, height: 750), parent: "root")
        let list = element("list", .list, "AXList", Rect(x: 0, y: 50, width: 300, height: 2000), parent: "left", focused: true)
        let point = Point(x: 100, y: 300)
        let surroundings = PointerSurroundings(pointer: point, screens: [windowFrame])
        func snapshot(_ items: [ScreenElement], scope: WindowCaptureIdentity?) -> AccessibilitySnapshot {
            var result = AccessibilitySnapshot(app: app, elements: items, capturedAt: .now, focusedElement: items.first(where: { $0.isFocused })?.id)
            result.windowCaptureIdentity = scope
            return result
        }
        func choose(_ items: [ScreenElement], scope: WindowCaptureIdentity? = window, keeping: ScrollAnchor? = nil) -> ScrollChoice? {
            ScrollAreaChooser.choose(in: snapshot(items, scope: scope), surroundings: surroundings, lastClick: nil, keeping: keeping, requireStablePanel: scope != nil)
        }
        let initial = choose([root,pane,right,list])!
        precondition(initial.area.id == pane.id && initial.anchor.stableID == pane.id)
        var noFocus = list; noFocus.isFocused = false
        precondition(choose([root,pane,right,noFocus],keeping:initial.anchor)?.area.id == pane.id)
        precondition(choose([root,right],keeping:initial.anchor) == nil)
        let different = WindowCaptureIdentity(pid: app.pid, token: 8, frame: windowFrame)
        precondition(choose([root,pane,right,list],scope:different,keeping:initial.anchor) == nil)
        precondition(choose([root,pane,right,list],scope:nil,keeping:initial.anchor) == nil)
        precondition(choose([root,pane,pane,right,list],keeping:initial.anchor) == nil)
        precondition(choose([root,pane,pane,right,list]) == nil)
        let overlap = element("other", .scrollArea, "AXScrollArea", pane.frame!, parent: "root")
        precondition(choose([root,pane,right,list,overlap],keeping:initial.anchor) == nil)
        precondition(choose([root,right])?.area.id == right.id)
        let legacy = choose([root,pane,right,list],scope:nil)!
        precondition(legacy.anchor.stableID == nil)
        precondition(choose([root,right],scope:nil,keeping:legacy.anchor)?.area.id == right.id)
        let visible = element("visible", .button, "AXButton", Rect(x: 400,y: 200,width: 80,height: 25),parent:"right")
        let clipped = element("clipped", .button, "AXButton", Rect(x: 400,y: 900,width: 80,height: 25),parent:"right")
        let unrelated = element("unrelated", .button, "AXButton", visible.frame!,parent:"root")
        let page = snapshot([root,pane,right,visible,clipped,unrelated],scope:window)
        precondition(ScrollAreaChooser.scopedRevealVisibility(of: visible.id,in:page) == .alreadyInsideViewport)
        precondition(ScrollAreaChooser.scopedRevealVisibility(of: clipped.id,in:page) == .outsideViewport)
        precondition(ScrollAreaChooser.scopedRevealVisibility(of: unrelated.id,in:page) == .unavailable)
        var duplicate = page;duplicate.elements.append(visible)
        precondition(ScrollAreaChooser.scopedRevealVisibility(of: visible.id,in:duplicate) == .unavailable)
        var detached = page;detached.windowCaptureIdentity=nil
        precondition(ScrollAreaChooser.scopedRevealVisibility(of: visible.id,in:detached) == .unavailable)
        let row = element("row", .row, "AXRow", Rect(x: 10,y: 200,width: 80,height: 25),parent:"list")
        // A row in the retained panel moves upward after a downward scroll.
        var old = snapshot([root,pane,right,list,row,visible],scope:window)
        old.capturedAt = Date(timeIntervalSince1970: 1)
        var new = old; new.capturedAt = Date(timeIntervalSince1970: 2)
        new.elements.firstIndex(where:{ $0.id == row.id }).map { index in
            let f = row.frame!
            new.elements[index].frame = Rect(x:f.minX,y:f.minY-25,width:f.size.width,height:f.size.height)
        }
        precondition(ScrollAreaChooser.observedVerticalMovement(initial.anchor,before:old,after:new,dy:-100))
        precondition(!ScrollAreaChooser.observedVerticalMovement(initial.anchor,before:old,after:new,dy:100))
        var unchanged=old; unchanged.capturedAt=new.capturedAt
        precondition(!ScrollAreaChooser.observedVerticalMovement(initial.anchor,before:old,after:unchanged,dy:-100))
        var unrelatedMotion=unchanged
        unrelatedMotion.elements[5].frame = Rect(x:400,y:175,width:80,height:25)
        precondition(!ScrollAreaChooser.observedVerticalMovement(initial.anchor,before:old,after:unrelatedMotion,dy:-100))
        new.windowCaptureIdentity = different
        precondition(!ScrollAreaChooser.observedVerticalMovement(initial.anchor,before:old,after:new,dy:-100))
        print("21 pure scoped scroll checks passed against real LumiereCore/Platform and updated chooser.")
    }
}
