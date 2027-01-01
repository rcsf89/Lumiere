import Foundation
import Testing
import LumiereCore
@testable import LumiereWindows

@Suite("Native ordinary snapshot projection (synthetic only)")
struct WindowsSnapshotProjectionTests {
    private func wire(_ id: String, role: String = "Button", parent: Int? = nil,
                      offscreen: Bool = false, pid: Int64 = 7) throws -> WindowsSnapshotElementJSON {
        var item: [String:Any] = [
            "id":id,"name":"fixture "+id,"role":role,"rect":[1,2,3,4],
            "enabled":true,"focusable":true,"focused":false,"offscreen":offscreen,"password":role=="Edit",
            "value":"synthetic-private","depth":1,"pid":pid,"class_name":"test",
            "framework":"fixture","automation_id":id,"web":false,"dialog":false,
            "scrolls":false,"multiline":false
        ]
        if let parent { item["parent"]=parent }
        return try JSONDecoder().decode(WindowsSnapshotElementJSON.self,from: JSONSerialization.data(withJSONObject:item))
    }

    private func build(_ item: WindowsSnapshotElementJSON,_ id: ElementID,_ parent: ElementID?) -> ScreenElement {
        ScreenElement(id:id,role:item.role=="Edit" ? .textField : .button,
            rawRole:item.role,subrole:item.password ? "AXSecureTextField" : nil,
            title:item.name,value:item.password ? nil : item.value,frame:Rect(x:1,y:2,width:3,height:4),
            isEnabled:item.enabled,isFocused:item.focused,parent:parent,depth:item.depth,
            app:.init(name:"fixture",pid:item.pid))
    }

    // Exact former projection/final filter order, same construction closure.
    private func reference(_ nodes: [WindowsSnapshotElementJSON], includeOffscreen: Bool,
                           roles: Set<ElementRole>?) -> [ScreenElement] {
        var elements=nodes.enumerated().map { index,node in
            var element=build(node,WindowsSnapshotProjection.shortID(at:index),nil)
            element.nativeID=WindowsSnapshotProjection.unambiguousNativeIDs(nodes)[index]
            return element
        }
        for (index,node) in nodes.enumerated() {
            if let parent=node.parent,elements.indices.contains(parent) { elements[index].parent=elements[parent].id }
        }
        if !includeOffscreen { elements=zip(elements,nodes).filter { !$1.offscreen }.map(\.0) }
        if let roles { elements=elements.filter { roles.contains($0.role) } }
        return elements
    }

    @Test func stableIDsAndOriginalParentIndicesSurviveAllExistingFilters() throws {
        let nodes = try [
            wire("0"), wire("1",parent:0,offscreen:true), wire("2",parent:1),
            wire("3",role:"Edit",parent:1), wire("4",parent:5), wire("5",parent:0),
            wire("",parent:Int.max), wire("0",parent:-1), wire("8",parent:8)
        ]
        for include in [false,true] {
            for roles: Set<ElementRole>? in [nil,[],[.button],[.textField],[.button,.textField]] {
                var visited:[String]=[]
                let projected=WindowsSnapshotProjection.ordinary(nodes,includeOffscreen:include,roles:roles) { item,id,parent in
                    visited.append(item.id)
                    return build(item,id,parent)
                }
                #expect(visited==nodes.map(\.id))
                #expect(projected==reference(nodes,includeOffscreen:include,roles:roles))
            }
        }
        let visible=WindowsSnapshotProjection.ordinary(nodes,includeOffscreen:false,roles:nil,build:build)
        // Short IDs by original order; runtime ID only in nativeID.
        #expect(visible.map(\.id.rawValue)==["e1","e3","e4","e5","e6","e7","e8","e9"])
        #expect(visible.first { $0.id.rawValue=="e3" }?.parent?.rawValue=="e2") // parent filtered; no speculative reparent
        #expect(visible.first { $0.id.rawValue=="e5" }?.parent?.rawValue=="e6") // deferred/forward parent
        #expect(visible.first { $0.id.rawValue=="e7" }?.parent==nil) // malformed out-of-range parent safely absent
        #expect(visible.first { $0.id.rawValue=="e4" }?.value==nil)
        // Duplicate runtime "0" (e1,e8) and empty runtime (e7): no native identity, no collision.
        #expect(visible.first { $0.id.rawValue=="e1" }?.nativeID==nil)
        #expect(visible.first { $0.id.rawValue=="e8" }?.nativeID==nil)
        #expect(visible.first { $0.id.rawValue=="e7" }?.nativeID==nil)
        #expect(visible.first { $0.id.rawValue=="e3" }?.nativeID?.rawValue=="2")
    }

    @Test func focusedShortIDOnlyWhenUnambiguous() throws {
        let nodes = try [wire("42,100"), wire("42,200"), wire("42,200"), wire("")]
        #expect(WindowsSnapshotProjection.focusedShortID("42,100", in: nodes)?.rawValue=="e1")
        #expect(WindowsSnapshotProjection.focusedShortID("42,200", in: nodes)==nil) // duplicate: no guess
        #expect(WindowsSnapshotProjection.focusedShortID("", in: nodes)==nil)
        #expect(WindowsSnapshotProjection.focusedShortID(nil, in: nodes)==nil)
        #expect(WindowsSnapshotProjection.focusedShortID("missing", in: nodes)==nil)
    }

    @Test func pidJSONRejectsOverflowBeforeAnyProjection() throws {
        for pid in [Int64(Int32.min),0,Int64(Int32.max)] {
            let item=try wire("fixture",pid:pid)
            #expect(Int64(item.pid)==pid)
        }
        for pid in [Int64(Int32.max)+1,Int64(Int32.min)-1,Int64.max,Int64.min] {
            #expect(throws: DecodingError.self) { try wire("fixture",pid:pid) }
        }
    }

    @Test func emptyTreeAndFilteredAllStillVisitNoExtraNodes() {
        let result=WindowsSnapshotProjection.ordinary([],includeOffscreen:false,roles:[]) { _,_,_ in
            fatalError("empty fixture must not call projection")
        }
        #expect(result.isEmpty)
    }
}
