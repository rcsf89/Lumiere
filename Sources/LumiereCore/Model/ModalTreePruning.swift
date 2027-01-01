import Foundation

/// Modal-aware pruning of one accessibility snapshot, for whoever lists its
/// elements under a budget (the planner first).
///
/// When a modal dialog or sheet is open, the window behind it cannot be used
/// until the dialog is answered, yet a flat snapshot mixes both trees and a
/// budget cut can spend itself on background controls the model must not
/// target, crowding out the dialog's own buttons. This policy only
/// classifies: the active modal subtree keeps its normal priority, everything
/// outside it is marked inert background so callers can demote and label it.
/// Nothing is removed here, and no element is made clickable or unclickable;
/// the safety gate still judges every step.
///
/// Detection reuses the signals the readers already emit, the same set
/// `DialogText` reads: a sheet (`AXSheet`) or a dialog subrole
/// (`AXDialog`, `AXSystemDialog`, `AXApplicationAlert`,
/// `AXApplicationAlertDialog`, `AXApplicationDialog` — on Windows the UIA
/// dialog/modal flags arrive as the last two). A popover is not modal and
/// never prunes.
///
/// Fail-open rules, so a doubtful read changes nothing:
/// - no modal root: every element is `.unaffected`;
/// - a modal root with no descendants in the snapshot (a reader that lost
///   the parents, a flat list): detected, but nothing is marked inert,
///   because the dialog's own controls cannot be told from the background;
/// - duplicate ids resolve to the first element, parent cycles stop the
///   walk, exactly as the other snapshot readers behave.
///
/// Nested or sibling dialogs: the innermost root is the active one
/// (greatest depth; on a tie, the root containing the focused element;
/// then last in reading order); an outer dialog's remaining
/// subtree is inert background like the rest of the window. Ancestors of the
/// active root are `.context`: they hold the dialog, they are not blocked
/// by it.
public enum ModalTreePruning {
    public enum Classification: Hashable, Sendable {
        /// No modal pruning applies to this snapshot.
        case unaffected
        /// The active modal root or inside its subtree.
        case activeModal
        /// An ancestor of the active modal root: the container holding it.
        case context
        /// Outside the active modal subtree while a modal is open: shown
        /// for context only, not usable until the dialog is answered.
        case inertBackground
    }

    public struct Result: Hashable, Sendable {
        /// Every modal root found, in reading order.
        public var modalRootIDs: [ElementID]
        /// The root whose subtree is active, when pruning applies. Nil when
        /// there is no modal, or when the fail-open rule left the snapshot
        /// unpruned.
        public var activeRootID: ElementID?
        /// One classification per element, parallel to the input order.
        public var classifications: [Classification]

        public var isPruning: Bool { activeRootID != nil }
        public var inertCount: Int { classifications.lazy.filter { $0 == .inertBackground }.count }
        public var activeCount: Int { classifications.lazy.filter { $0 == .activeModal }.count }

        public func classification(of id: ElementID, in elements: [ScreenElement]) -> Classification {
            guard let index = elements.firstIndex(where: { $0.id == id }),
                  classifications.indices.contains(index) else { return .unaffected }
            return classifications[index]
        }
    }

    private static let modalSubroles: Set<String> = [
        "AXDialog", "AXSystemDialog", "AXApplicationAlert",
        "AXApplicationAlertDialog", "AXApplicationDialog",
    ]

    /// Whether the reader marked this element as a modal dialog or sheet.
    public static func isModalRoot(_ element: ScreenElement) -> Bool {
        element.rawRole == "AXSheet"
            || element.subrole.map(modalSubroles.contains) == true
    }

    public static func classify(_ elements: [ScreenElement]) -> Result {
        let roots = elements.indices.filter { isModalRoot(elements[$0]) }
        let unpruned = Result(
            modalRootIDs: roots.map { elements[$0].id },
            activeRootID: nil,
            classifications: [Classification](repeating: .unaffected, count: elements.count)
        )
        guard !roots.isEmpty else { return unpruned }

        var indexByID: [ElementID: Int] = [:]
        indexByID.reserveCapacity(elements.count)
        for (index, element) in elements.enumerated() where indexByID[element.id] == nil {
            indexByID[element.id] = index
        }
        var children: [Int: [Int]] = [:]
        for (index, element) in elements.enumerated() {
            guard let parent = element.parent, let at = indexByID[parent], at != index else { continue }
            children[at, default: []].append(index)
        }

        // Innermost root wins; on a tie the last in reading order is the one
        // opened most recently. A root inside another root's subtree is
        // deeper in the tree even when its recorded depth lies, so depth in
        // the parent chain decides, not the `depth` field.
        func chainDepth(of index: Int) -> Int {
            var depth = 0
            var seen: Set<Int> = [index]
            var parent = elements[index].parent.flatMap { indexByID[$0] }
            while let at = parent, seen.insert(at).inserted {
                depth += 1
                parent = elements[at].parent.flatMap { indexByID[$0] }
            }
            return depth
        }
        // Tie-break among equally deep roots: the one containing the
        // focused element is the dialog actually being answered; only then
        // does last-in-reading-order decide.
        func subtree(of root: Int) -> Set<Int> {
            var seen: Set<Int> = [root]
            var queue = [root]
            while let at = queue.popLast() {
                for child in children[at] ?? [] where seen.insert(child).inserted {
                    queue.append(child)
                }
            }
            return seen
        }
        let focused = Set(elements.indices.filter { elements[$0].isFocused })
        func containsFocus(_ root: Int) -> Bool {
            !focused.isEmpty && !subtree(of: root).isDisjoint(with: focused)
        }
        let active = roots.max {
            (chainDepth(of: $0), containsFocus($0) ? 1 : 0, $0)
                < (chainDepth(of: $1), containsFocus($1) ? 1 : 0, $1)
        }!

        // The active subtree, by parent links only. Without descendants the
        // dialog's controls cannot be told from the background: fail open.
        let subtree = subtree(of: active)
        guard subtree.count > 1 else { return unpruned }

        var classifications = [Classification](repeating: .inertBackground, count: elements.count)
        for index in subtree { classifications[index] = .activeModal }
        var seen: Set<Int> = [active]
        var parent = elements[active].parent.flatMap { indexByID[$0] }
        while let at = parent, seen.insert(at).inserted {
            if classifications[at] == .inertBackground { classifications[at] = .context }
            parent = elements[at].parent.flatMap { indexByID[$0] }
        }
        return Result(
            modalRootIDs: roots.map { elements[$0].id },
            activeRootID: elements[active].id,
            classifications: classifications
        )
    }

    public static func classify(_ snapshot: AccessibilitySnapshot) -> Result {
        classify(snapshot.elements)
    }
}
