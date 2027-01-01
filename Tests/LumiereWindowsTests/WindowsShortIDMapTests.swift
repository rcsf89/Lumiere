import Foundation
import Testing
import LumiereCore
@testable import LumiereWindows

/// Map/resolution cases for snapshot-scoped short IDs. These pin the
/// fail-closed rules: generation-scoped resolution, no raw fallback
/// for short-format IDs, approved identity travelling with the call,
/// and a map built before filtering.
@Suite("Short ID map resolution (synthetic only)")
struct WindowsShortIDMapTests {
    private func wire(_ id: String, parent: Int? = nil,
                      offscreen: Bool = false) throws -> WindowsSnapshotElementJSON {
        var item: [String: Any] = [
            "id": id, "name": "fixture", "role": "Button", "rect": [1, 2, 3, 4],
            "enabled": true, "focusable": true, "focused": false,
            "offscreen": offscreen, "password": false,
            "depth": 1, "pid": 7, "class_name": "test", "framework": "fixture",
            "automation_id": id, "web": false, "dialog": false,
            "scrolls": false, "multiline": false
        ]
        if let parent { item["parent"] = parent }
        return try JSONDecoder().decode(
            WindowsSnapshotElementJSON.self,
            from: JSONSerialization.data(withJSONObject: item))
    }

    private func element(_ id: String, nativeID: String? = nil) -> ScreenElement {
        var element = ScreenElement(
            id: ElementID(rawValue: id), role: .button, rawRole: "Button",
            subrole: nil, title: "fixture", value: nil,
            frame: Rect(x: 1, y: 2, width: 3, height: 4),
            isEnabled: true, isFocused: false, parent: nil, depth: 1,
            app: .init(name: "fixture", pid: 7))
        element.nativeID = nativeID.map { ElementID(rawValue: $0) }
        return element
    }

    @Test func mapCoversFilteredNodesBecauseItRecordsBeforeFiltering() throws {
        // e2 is offscreen and would be filtered from the projection;
        // it is still e3's parent and must resolve.
        let nodes = try [wire("42,1"), wire("42,2", offscreen: true),
                         wire("42,3", parent: 1)]
        var map = WindowsShortIDMap()
        let generation = map.record(nodes)
        #expect(map.resolve(ElementID(rawValue: "e2"), generation: generation) == "42,2")
        #expect(map.resolve(ElementID(rawValue: "e3"), generation: generation) == "42,3")
    }

    @Test func oldGenerationNeverResolvesToNewOwner() throws {
        var map = WindowsShortIDMap()
        let generationA = map.record(try [wire("42,100"), wire("42,101")])
        #expect(map.resolve(ElementID(rawValue: "e1"), generation: generationA) == "42,100")

        // Snapshot B: e1 now names a different element.
        let generationB = map.record(try [wire("42,200"), wire("42,100")])
        #expect(generationB > generationA)
        // The A-issued e1 must refuse, never resolve to B's owner.
        #expect(map.resolve(ElementID(rawValue: "e1"), generation: generationA) == nil)
        #expect(map.resolve(ElementID(rawValue: "e1"), generation: generationB) == "42,200")
        #expect(map.resolve(ElementID(rawValue: "e2"), generation: generationB) == "42,100")
    }

    @Test func approvedIdentityTravelsWithTheCallAcrossSnapshots() throws {
        var map = WindowsShortIDMap()
        _ = map.record(try [wire("42,100")])
        let approved = element("e1", nativeID: "42,100")
        // A newer snapshot reassigns e1; the approved mutation still
        // targets its own element, or would refuse — never the new one.
        _ = map.record(try [wire("42,200")])
        #expect(map.resolve(approved: approved) == "42,100")
    }

    @Test func shortFormatOutsideMapFailsClosedWithoutRawFallback() throws {
        var map = WindowsShortIDMap()
        let generation = map.record(try [wire("42,100")])
        for raw in ["e7", "e0", "e01", "e999999"] {
            #expect(map.resolve(ElementID(rawValue: raw), generation: generation) == nil)
        }
        // Approved short ID with no native identity (empty/duplicate
        // runtime at snapshot time) refuses too.
        #expect(map.resolve(approved: element("e7")) == nil)
        #expect(map.resolve(approved: element("e1")) == nil)
    }

    @Test func rawFallbackOnlyForRuntimeFormat() throws {
        var map = WindowsShortIDMap()
        let generation = map.record(try [wire("42,100")])
        for raw in ["42,100", "-1,2", "7", "0,-2147483648,2147483647"] {
            #expect(map.resolve(ElementID(rawValue: raw), generation: generation) == raw)
            #expect(map.resolve(approved: element(raw)) == raw)
        }
        for raw in ["", "e", "42,", ",42", "42,a", " 42", "42 ", "4.2", "+42", "--1"] {
            #expect(map.resolve(ElementID(rawValue: raw), generation: generation) == nil)
            #expect(map.resolve(approved: element(raw)) == nil)
        }
    }

    @Test func duplicateAndEmptyRuntimeIDsAreAbsentFromMap() throws {
        let nodes = try [wire("42,100"), wire(""), wire("42,100"), wire("42,300")]
        var map = WindowsShortIDMap()
        let generation = map.record(nodes)
        #expect(map.resolve(ElementID(rawValue: "e1"), generation: generation) == nil)
        #expect(map.resolve(ElementID(rawValue: "e2"), generation: generation) == nil)
        #expect(map.resolve(ElementID(rawValue: "e3"), generation: generation) == nil)
        #expect(map.resolve(ElementID(rawValue: "e4"), generation: generation) == "42,300")
    }

    @Test func emptySnapshotRetiresPreviousIDs() throws {
        var map = WindowsShortIDMap()
        let generationA = map.record(try [wire("42,100")])
        let generationB = map.record([])
        #expect(generationB > generationA)
        #expect(map.resolve(ElementID(rawValue: "e1"), generation: generationA) == nil)
        #expect(map.resolve(ElementID(rawValue: "e1"), generation: generationB) == nil)
    }

    @Test func generationIsMonotonicAcrossRecords() throws {
        var map = WindowsShortIDMap()
        var last: UInt64 = 0
        for _ in 0..<5 {
            let generation = map.record(try [wire("42,100")])
            #expect(generation > last)
            last = generation
        }
    }

    // Depends on the integration decision to exclude nativeID from
    // serialization, like nativePrivacyMaskBounds. If nativeID is
    // deliberately serialized instead, replace this with a test that
    // pins exactly where it may appear.
    @Test func nativeIDIsNotSerialized() throws {
        let approved = element("e1", nativeID: "42,100")
        let data = try JSONEncoder().encode(approved)
        #expect(!String(decoding: data, as: UTF8.self).contains("42,100"))
        let decoded = try JSONDecoder().decode(ScreenElement.self, from: data)
        #expect(decoded.nativeID == nil)
    }

    @Test func pinnedIDSurvivesSnapshotReassigningShortID() throws {
        // Race from the review: pin approved e1 -> X, a newer snapshot
        // reassigns e1 -> Y, then the ElementID-only mutation arrives.
        // It must still name X, never Y.
        let registry = WindowsElementIdentityRegistry()
        _ = registry.recordSnapshot(try [wire("42,100")])
        let approved = element("e1", nativeID: "42,100")
        let pinID = registry.registerPin(runtimeID: "42,100", approved: approved)
        _ = registry.recordSnapshot(try [wire("42,200")])
        #expect(registry.resolveForMutation(pinID)?.runtimeID == "42,100")
        #expect(registry.resolveForMutation(pinID)?.pinned?.approved.nativeID?.rawValue == "42,100")
        // The bare short ID carries no generation/identity: refuse,
        // never resolve through the latest map to the new owner.
        #expect(registry.resolveForMutation(ElementID(rawValue: "e1")) == nil)
        // Generation-scoped resolution still works for its holder.
        #expect(registry.resolve(ElementID(rawValue: "e1"), generation: registry.generation) == "42,200")
        #expect(registry.resolve(ElementID(rawValue: "e1"), generation: registry.generation - 1) == nil)
    }

    @Test func pinIDsAreNeverReusedAndEvictedPinsFailClosed() throws {
        let registry = WindowsElementIdentityRegistry()
        var ids: [ElementID] = []
        for index in 0...WindowsElementIdentityRegistry.maximumPinnedHandles {
            ids.append(registry.registerPin(runtimeID: "42,\(index)",
                                            approved: element("e1", nativeID: "42,\(index)")))
        }
        #expect(Set(ids).count == ids.count)
        #expect(registry.resolveForMutation(ids[0]) == nil) // evicted: refuse, not the newest
        #expect(registry.resolveForMutation(ids[ids.count - 1])?.runtimeID
                == "42,\(WindowsElementIdentityRegistry.maximumPinnedHandles)")
        #expect(registry.resolveForMutation(ElementID(rawValue: "pin-999")) == nil)
        #expect(registry.resolveForMutation(ElementID(rawValue: "pin-")) == nil)
    }

    @Test func nativeRawValueNeverFallsBackToScopedID() {
        #expect(element("e7").nativeRawValue == nil)
        #expect(element("pin-3").nativeRawValue == nil)
        #expect(element("e7", nativeID: "42,100").nativeRawValue == "42,100")
        #expect(element("42,100").nativeRawValue == "42,100")
    }
}
