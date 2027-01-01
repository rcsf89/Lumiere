import Foundation
import Testing
@testable import LumiereCore

private func element(
    _ id: String,
    role: ElementRole = .button,
    rawRole: String? = nil,
    subrole: String? = nil,
    parent: String? = nil,
    depth: Int = 0,
    focused: Bool = false
) -> ScreenElement {
    ScreenElement(
        id: ElementID(rawValue: id),
        role: role,
        rawRole: rawRole ?? "AXButton",
        subrole: subrole,
        isFocused: focused,
        parent: parent.map { ElementID(rawValue: $0) },
        depth: depth
    )
}

/// Window with a background button and a sheet holding OK/Cancel.
private func sheetSnapshot() -> [ScreenElement] {
    [
        element("e1", role: .window, rawRole: "AXWindow"),
        element("e2", parent: "e1", depth: 1),
        element("e3", role: .group, rawRole: "AXSheet", parent: "e1", depth: 1),
        element("e4", parent: "e3", depth: 2),
        element("e5", parent: "e3", depth: 2),
    ]
}

@Test func modalSheetMarksBackgroundInertAndKeepsSubtreeActive() {
    let result = ModalTreePruning.classify(sheetSnapshot())
    #expect(result.isPruning)
    #expect(result.modalRootIDs == [ElementID(rawValue: "e3")])
    #expect(result.activeRootID == ElementID(rawValue: "e3"))
    #expect(result.classifications == [.context, .inertBackground, .activeModal, .activeModal, .activeModal])
    #expect(result.inertCount == 1)
    #expect(result.activeCount == 3)
}

@Test func dialogSubrolesAreModalRootsButPopoverIsNot() {
    for subrole in ["AXDialog", "AXSystemDialog", "AXApplicationAlert",
                    "AXApplicationAlertDialog", "AXApplicationDialog"] {
        #expect(ModalTreePruning.isModalRoot(element("e1", role: .window, rawRole: "AXWindow", subrole: subrole)))
    }
    #expect(!ModalTreePruning.isModalRoot(element("e1", role: .group, rawRole: "AXPopover")))
    #expect(!ModalTreePruning.isModalRoot(element("e1", role: .window, rawRole: "AXWindow")))
}

@Test func noModalLeavesEverythingUnaffected() {
    let result = ModalTreePruning.classify([
        element("e1", role: .window, rawRole: "AXWindow"),
        element("e2", parent: "e1", depth: 1),
    ])
    #expect(!result.isPruning)
    #expect(result.modalRootIDs.isEmpty)
    #expect(result.classifications == [.unaffected, .unaffected])
}

@Test func modalRootWithoutDescendantsFailsOpen() {
    // A reader that lost the parents: the dialog is seen, its controls are
    // not distinguishable from the background, so nothing is demoted.
    let result = ModalTreePruning.classify([
        element("e1", role: .window, rawRole: "AXWindow"),
        element("e2"),
        element("e3", role: .group, rawRole: "AXSheet"),
        element("e4"),
    ])
    #expect(!result.isPruning)
    #expect(result.modalRootIDs == [ElementID(rawValue: "e3")])
    #expect(result.classifications.allSatisfy { $0 == .unaffected })
}

@Test func innermostNestedDialogIsActiveAndOuterSubtreeIsInert() {
    let result = ModalTreePruning.classify([
        element("e1", role: .window, rawRole: "AXWindow"),
        element("e2", role: .group, rawRole: "AXSheet", parent: "e1", depth: 1),
        element("e3", parent: "e2", depth: 2),
        element("e4", role: .window, rawRole: "AXWindow", subrole: "AXDialog", parent: "e2", depth: 2),
        element("e5", parent: "e4", depth: 3),
    ])
    #expect(result.activeRootID == ElementID(rawValue: "e4"))
    #expect(result.classifications == [.context, .context, .inertBackground, .activeModal, .activeModal])
}

@Test func lastSiblingDialogWinsOnDepthTie() {
    let result = ModalTreePruning.classify([
        element("e1", role: .window, rawRole: "AXWindow"),
        element("e2", role: .group, rawRole: "AXSheet", parent: "e1", depth: 1),
        element("e3", parent: "e2", depth: 2),
        element("e4", role: .group, rawRole: "AXSheet", parent: "e1", depth: 1),
        element("e5", parent: "e4", depth: 2),
    ])
    #expect(result.activeRootID == ElementID(rawValue: "e4"))
    #expect(result.classifications == [.context, .inertBackground, .inertBackground, .activeModal, .activeModal])
}

@Test func parentCyclesAndDuplicateIDsDoNotHangOrPruneWrongly() {
    let result = ModalTreePruning.classify([
        element("e1", role: .group, rawRole: "AXSheet", parent: "e2"),
        element("e2", parent: "e1", depth: 1),
        element("e2", parent: "e1", depth: 1),
        element("e3", parent: "e3"),
    ])
    #expect(result.isPruning)
    #expect(result.classifications[0] == .activeModal)
    #expect(result.classifications[1] == .activeModal)
    #expect(result.classifications[3] == .inertBackground)
}

@Test func emptySnapshotClassifiesEmpty() {
    let result = ModalTreePruning.classify([ScreenElement]())
    #expect(!result.isPruning)
    #expect(result.classifications.isEmpty)
}


@Test func focusedSiblingDialogWinsDepthTieOverReadingOrder() {
    let result = ModalTreePruning.classify([
        element("e1", role: .window, rawRole: "AXWindow"),
        element("e2", role: .group, rawRole: "AXSheet", parent: "e1", depth: 1),
        element("e3", parent: "e2", depth: 2, focused: true),
        element("e4", role: .group, rawRole: "AXSheet", parent: "e1", depth: 1),
        element("e5", parent: "e4", depth: 2),
    ])
    #expect(result.activeRootID == ElementID(rawValue: "e2"))
    #expect(result.classifications == [.context, .activeModal, .activeModal, .inertBackground, .inertBackground])
}
