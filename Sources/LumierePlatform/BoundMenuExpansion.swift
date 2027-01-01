import LumiereCore

/// A provider-reported binary ExpandCollapseState, tied to one retained handle.
/// A partial, leaf, substituted/default or unavailable state is never represented.
public struct BoundMenuExpansionState: Equatable, Sendable {
    public let expanded: Bool
    public let generation: UInt64
    public let rootGeneration: UInt64
    public init(expanded: Bool, generation: UInt64, rootGeneration: UInt64) {
        self.expanded = expanded; self.generation = generation; self.rootGeneration = rootGeneration
    }
}

public enum BoundMenuExpansionOutcome: Equatable, Sendable {
    case already(BoundMenuExpansionState)
    case changed(BoundMenuExpansionState)
    case notSent
    case unconfirmed
}

/// Deliberately separate from AccessibilityReader.perform: neither a successful
/// request nor a matching screen diff is proof that this menu changed state.
public protocol WindowBoundMenuExpanding: Sendable {
    func setMenuExpansion(_ expanded: Bool, of element: ScreenElement, within window: WindowCaptureIdentity,
                          requiring prior: BoundMenuExpansionState?) async -> BoundMenuExpansionOutcome
}

/// State machine shared by direct explicit expansion and closed-menu navigation.
/// All closures operate within the SAME target/physical lease. A new menu
/// operation may additionally require the original generation and original state.
/// Nothing here selects an item, polls, infers a toggle, retries or rolls back.
public enum BoundMenuExpansionTransaction {
    public enum Dispatch: Sendable { case accepted, notSent, uncertain }

    public static func run(expanded: Bool, requiring prior: BoundMenuExpansionState? = nil,
        allowed: @Sendable () -> Bool, read: @Sendable () async -> BoundMenuExpansionState?,
        send: @Sendable (BoundMenuExpansionState, Bool) async -> Dispatch) async -> BoundMenuExpansionOutcome {
        guard !Task.isCancelled, allowed(), let before = await read(), before.generation != 0, before.rootGeneration != 0,
              !Task.isCancelled, allowed(), prior == nil || prior == before else { return .notSent }
        let wanted = BoundMenuExpansionState(expanded: expanded, generation: before.generation, rootGeneration: before.rootGeneration)
        if before.expanded == expanded {
            guard await read() == wanted, !Task.isCancelled, allowed() else { return .notSent }
            return .already(wanted) // no native mutation or progress pulse
        }
        switch await send(before, expanded) {
        case .notSent: return .notSent
        case .uncertain: return .unconfirmed
        case .accepted:
            guard !Task.isCancelled, allowed(), await read() == wanted,
                  !Task.isCancelled, allowed() else { return .unconfirmed }
            return .changed(wanted)
        }
    }
}
