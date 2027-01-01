import CWinUIA
import Foundation
import WinSDK
import LumiereCore
import LumierePlatform
import LumiereRuntime

/// Routing-time callers name a command but do not possess an approved
/// executable *target*. A window/root TaskLocal from an unrelated step
/// supplies identity, not permission to search for and invoke that command.
/// Visible menu commands use the ordinary approved executor path instead.
public struct WindowsMenuCommand: WindowBoundMenuCommandReporting, Sendable {
    // Preserve assembly/source compatibility, without retaining a host,
    // a reader, a desktop capability or a mutation closure in this port.
    public init(
        reader _: WindowsAccessibilityReader? = nil,
        hostPolicy _: WindowsInputHostPolicy? = nil,
        isActive _: @escaping @Sendable () -> Bool = { true }
    ) {}

    public func pressMenuItem(titledAnyOf _: [String], in _: AppRef, timeout _: Duration) async -> MenuCommandOutcome {
        // There is no per-command, post-confirmation authority on this
        // interface. Even a coincidentally inherited matching window, bound
        // lease or title must not be used to mint one. This port cannot
        // certify absence, so it must never invite an alternate shortcut.
        .blockedBeforeCommand
    }

    /// Clamps timeout to `[10ms, 400ms]` to prevent indefinite UIA stalls while
    /// giving closed-menu expansion enough room to collapse cleanly.
    static func boundedSeconds(_ timeout: Duration) -> Double {
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        return max(0.01, min(0.4, seconds))
    }

    // MARK: - Pure Search and Press Engine (testable without live UIA)

    /// Diagnostic result of one closed-menu command lookup.
    struct Search: Equatable, Sendable {
        enum Reason: String, Sendable {
            case pressed
            case notFound
            case disabled
            case ambiguous
            case noMenuBar
            case focusLost
            case scopeMismatch
            case unauthorized
            case cancelled
            case timedOut
            case refused
            case unclear
        }

        var result: MenuCommandOutcome
        var reason: Reason
        var menusRead = 0
        var itemsRead = 0
        var matchedCount = 0
    }

    /// How the target application answered a menu press.
    enum PressAnswer: Equatable, Sendable {
        case done
        /// Refused before any effect happened (item gone, disabled, or rejected).
        case refused
        /// Press was sent and outcome could not be proven refused; never fall back to a key.
        case unclear
    }

    private struct Candidate<Element: Sendable>: Sendable {
        var topMenu: Element
        var item: Element
        var binding: WindowsMenuChildBinding
        var opened: BoundMenuExpansionState?
    }

    /// Searches top-level menus (already visible or safely expanded and collapsed
    /// one at a time) within the verified foreground window. Fails closed if more
    /// than one enabled item matches `titles`, if focus or window scope changes,
    /// if authorization fails, or if cancelled/timed out.
    static func press<Bar: WindowsCommandMenuBar>(
        titles: [String],
        in bar: Bar,
        isCancelled: @Sendable () -> Bool,
        isPastDeadline: @Sendable () -> Bool,
        willPress: @Sendable () -> Void = {}
    ) async -> Search {
        let wanted = Set(titles.map(ScreenIntentResolver.normalizedName).filter { !$0.isEmpty })
        guard !wanted.isEmpty else { return Search(result: .notPressed, reason: .notFound) }
        guard !isCancelled() else { return Search(result: .blockedBeforeCommand, reason: .cancelled) }
        guard bar.isAuthorized() else { return Search(result: .blockedBeforeCommand, reason: .unauthorized) }
        guard let initialWindow = bar.verifyForegroundWindow() else {
            return Search(result: .blockedBeforeCommand, reason: .scopeMismatch)
        }
        guard !isPastDeadline() else { return Search(result: .blockedBeforeCommand, reason: .timedOut) }

        guard let topMenus = await bar.topMenus(in: initialWindow) else {
            return Search(result: .blockedBeforeCommand, reason: .unclear)
        }
        guard !topMenus.isEmpty else {
            return Search(result: .notPressed, reason: .noMenuBar)
        }

        var search = Search(result: .notPressed, reason: .notFound)
        var candidates: [Candidate<Bar.Element>] = []
        // An interrupted search cannot justify a key fallback. Positively
        // blocked before the command is distinct from uncertain native dispatch.
        func interrupted(_ reason: Search.Reason, unknown: Bool = false) -> Search {
            var result = search
            result.result = unknown ? .unconfirmed : .blockedBeforeCommand
            result.reason = reason
            return result
        }
        func barrier() -> Search.Reason? {
            if isCancelled() { return .cancelled }
            if isPastDeadline() { return .timedOut }
            if bar.verifyForegroundWindow() != initialWindow { return .focusLost }
            if !bar.isAuthorized() { return .unauthorized }
            return nil
        }
        for menu in topMenus {
            if let reason = barrier() { return interrupted(reason) }
            guard var items = await bar.directItems(of: menu, in: initialWindow) else { return interrupted(.unclear) }
            var opened: BoundMenuExpansionState?, observedParent: BoundMenuExpansionState?
            if items.isEmpty {
                guard bar.canExpand(menu) else { return interrupted(.refused) }
                if let reason = barrier() { return interrupted(reason) }
                switch await bar.setExpansion(true, of: menu, in: initialWindow, requiring: nil) {
                case let .changed(s):
                    guard s.expanded, s.generation != 0, s.rootGeneration != 0 else { return interrupted(.unclear, unknown: true) }
                    opened = s; observedParent = s
                case let .already(s):
                    guard s.expanded, s.generation != 0, s.rootGeneration != 0 else { return interrupted(.unclear) }
                    observedParent = s // Already open: never claim ownership or close it.
                case .notSent: return interrupted(.refused) // cannot exclude matches here
                case .unconfirmed: return interrupted(.unclear, unknown: true)
                }
                if let reason = barrier() { return interrupted(reason) }
                guard let fresh = await bar.directItems(of: menu, in: initialWindow) else { return interrupted(.unclear) }
                items = fresh
            }
            search.menusRead += 1
            for item in items {
                if let reason = barrier() { return interrupted(reason) }
                search.itemsRead += 1
                guard let title = bar.title(of: item), wanted.contains(ScreenIntentResolver.normalizedName(title)) else { continue }
                guard !bar.isBlockedControl(item) else { return interrupted(.refused) }
                guard bar.isEnabled(item) else { return interrupted(.disabled) }
                guard let binding = await bar.binding(of: item, under: menu, in: initialWindow),
                      binding.item != 0, binding.parent != 0, binding.root != 0,
                      observedParent.map({ $0.generation == binding.parent && $0.rootGeneration == binding.root }) ?? true else {
                    return interrupted(.unclear)
                }
                candidates.append(Candidate(topMenu: menu, item: item, binding: binding, opened: opened))
                if candidates.count > 1 { break }
            }
            // Only reverse a confirmed opening from this lookup, on the same
            // retained parent/root + physical revision; never after uncertainty.
            if let opened {
                if let reason = barrier() { return interrupted(reason) }
                switch await bar.setExpansion(false, of: menu, in: initialWindow, requiring: opened) {
                case let .changed(closed) where !closed.expanded && closed.generation == opened.generation
                                                    && closed.rootGeneration == opened.rootGeneration: break
                case .notSent, .already: return interrupted(.refused)
                default: return interrupted(.unclear, unknown: true)
                }
            }
            search.matchedCount = candidates.count
            if candidates.count > 1 { return interrupted(.ambiguous) }
        }
        guard let only = candidates.first else {
            search.reason = .notFound
            return search // completed scan without a command or outstanding mutation
        }
        if let reason = barrier() { return interrupted(reason) }
        if let opened = only.opened {
            let closed = BoundMenuExpansionState(expanded: false, generation: opened.generation, rootGeneration: opened.rootGeneration)
            switch await bar.setExpansion(true, of: only.topMenu, in: initialWindow, requiring: closed) {
            case let .changed(reopened) where reopened == opened: break
            case .notSent, .already: return interrupted(.refused)
            default: return interrupted(.unclear, unknown: true)
            }
        }
        if let reason = barrier() { return interrupted(reason) }
        // Never press the stale item collected before collapsing the menu.
        guard let reread = await bar.directItems(of: only.topMenu, in: initialWindow) else { return interrupted(.unclear) }
        let matches = reread.filter { item in
            guard let title = bar.title(of: item) else { return false }
            return wanted.contains(ScreenIntentResolver.normalizedName(title))
        }
        guard matches.count == 1, let live = matches.first, bar.isEnabled(live), !bar.isBlockedControl(live),
              bar.sameApprovedItem(only.item, live), await bar.binding(of: live, under: only.topMenu, in: initialWindow) == only.binding
        else { return interrupted(.unclear) }
        if let reason = barrier() { return interrupted(reason) }
        willPress()
        switch await bar.press(live, under: only.topMenu, in: initialWindow, bound: only.binding) {
        case .done: search.result = .pressed; search.reason = .pressed
        case .refused: return interrupted(.refused)
        case .unclear: return interrupted(.unclear, unknown: true)
        }
        return search
    }
}

/// Three generations from the same observation, not an executable handle.
/// Comparing only the item ID would miss a replaced menu/root.
struct WindowsMenuChildBinding: Equatable, Sendable {
    let item, parent, root: UInt64
}

/// Menu bar abstraction for `WindowsMenuCommand` (live UIA or deterministic test double).
protocol WindowsCommandMenuBar: Sendable {
    associatedtype Element: Sendable
    func isAuthorized() -> Bool
    func verifyForegroundWindow() -> WindowsWindowObservation?
    func topMenus(in window: WindowsWindowObservation) async -> [Element]?
    func directItems(of topMenu: Element, in window: WindowsWindowObservation) async -> [Element]?
    func canExpand(_ topMenu: Element) -> Bool
    func setExpansion(_ expanded: Bool, of menu: Element, in window: WindowsWindowObservation,
                      requiring: BoundMenuExpansionState?) async -> BoundMenuExpansionOutcome
    func binding(of item: Element, under menu: Element, in window: WindowsWindowObservation) async -> WindowsMenuChildBinding?
    func sameApprovedItem(_ approved: Element, _ live: Element) -> Bool
    func title(of item: Element) -> String?
    func isEnabled(_ item: Element) -> Bool
    func isBlockedControl(_ item: Element) -> Bool
    func press(_ item: Element, under menu: Element, in window: WindowsWindowObservation,
               bound: WindowsMenuChildBinding) async -> WindowsMenuCommand.PressAnswer
}

/// Live Windows UIA implementation backed by `WindowsAccessibilityReader`,
/// Win32 foreground verification, and `WindowsInputHostPolicy`.
private struct UIAWindowsCommandMenuBar: WindowsCommandMenuBar {
    let app: AppRef
    let reader: WindowsAccessibilityReader
    let hostPolicy: WindowsInputHostPolicy
    let isActive: @Sendable () -> Bool
    let deadline: ContinuousClock.Instant

    func isAuthorized() -> Bool {
        guard !Task.isCancelled, isActive() else { return false }
        // Passive fences do not send a message to the capsule/host. The live
        // typed dispatch performs full host authorization on its bounded worker.
        return (try? hostPolicy.validateActionWindow()) != nil && isActive()
    }

    func verifyForegroundWindow() -> WindowsWindowObservation? {
        guard let window = foregroundWindow(),
              window.isVisible,
              !IsIconic(window.handle),
              window.pid == app.pid,
              !reader.ownProcessIDs.contains(window.pid),
              window.frame.size.width > 0,
              window.frame.size.height > 0 else {
            return nil
        }
        let observation = WindowsWindowObservation(
            pid: window.pid,
            token: handleValue(window.handle),
            frame: window.frame
        )
        if let evidence = ActionWindowContext.current {
            guard observation.captureIdentity == evidence.identity else { return nil }
        }
        return observation
    }

    func topMenus(in window: WindowsWindowObservation) async -> [ScreenElement]? {
        guard let snapshot = try? await reader.snapshot(
            AccessibilityQuery(app: app, maxElements: 160, maxDepth: 4, interactiveOnly: false, includeOffscreen: false),
            selectedWindow: window.token, readAllowed: isActive, until: deadline
        ), isActive(), snapshot.windowCaptureIdentity == window.captureIdentity,
           !snapshot.truncated, Set(snapshot.elements.map(\.id)).count == snapshot.elements.count else {
            return nil
        }
        let menuBars = snapshot.elements.filter { $0.role == .menuBar || $0.rawRole == "AXMenuBar" }
        guard !menuBars.isEmpty else { return [] }
        let barIDs = Set(menuBars.map(\.id))
        let topLevel = snapshot.elements.filter { element in
            guard element.role == .menuItem || element.role == .menu else { return false }
            guard let parent = element.parent else { return false }
            return barIDs.contains(parent)
        }
        return topLevel
    }

    func directItems(of topMenu: ScreenElement, in window: WindowsWindowObservation) async -> [ScreenElement]? {
        guard let snapshot = try? await reader.snapshot(
            AccessibilityQuery(app: app, maxElements: 240, maxDepth: 6, interactiveOnly: false, includeOffscreen: false),
            selectedWindow: window.token, readAllowed: isActive, until: deadline
        ), isActive(), snapshot.windowCaptureIdentity == window.captureIdentity,
           !snapshot.truncated, Set(snapshot.elements.map(\.id)).count == snapshot.elements.count else {
            return nil
        }
        guard let recentParent = snapshot.elements.first(where: { $0.id == topMenu.id }),
              sameApprovedItem(topMenu, recentParent) else { return nil }
        var directParents: Set<ElementID> = [topMenu.id]
        // In Windows UIA, a MenuItem in a MenuBar often owns an intermediate Menu container
        // whose direct children are the menu's items.
        for element in snapshot.elements where element.parent == topMenu.id && element.role == .menu {
            directParents.insert(element.id)
        }
        let items = snapshot.elements.filter { element in
            element.role == .menuItem && element.parent.map(directParents.contains) == true
        }
        return items
    }

    func canExpand(_ topMenu: ScreenElement) -> Bool {
        topMenu.role == .menuItem && topMenu.isEnabled && topMenu.actions.contains("AXExpand")
    }

    func setExpansion(_ expanded: Bool, of menu: ScreenElement, in window: WindowsWindowObservation,
                      requiring prior: BoundMenuExpansionState?) async -> BoundMenuExpansionOutcome {
        guard isAuthorized() else { return .notSent }
        return await reader.setMenuExpansion(expanded, of: menu, within: window.captureIdentity, requiring: prior)
    }

    func binding(of item: ScreenElement, under menu: ScreenElement, in window: WindowsWindowObservation) async -> WindowsMenuChildBinding? {
        guard isAuthorized() else { return nil }
        return await reader.boundMenuChild(item, of: menu, within: window.captureIdentity)
    }

    func sameApprovedItem(_ approved: ScreenElement, _ live: ScreenElement) -> Bool {
        approved.nativeRawValue != nil && approved.nativeRawValue == live.nativeRawValue && approved.parent == live.parent && approved.frame == live.frame
            && approved.title?.utf16.elementsEqual((live.title ?? "").utf16) == true
            && (approved.help ?? "").utf16.elementsEqual((live.help ?? "").utf16)
            && ElementIdentity.mismatch(approved: approved, live: live) == nil
    }

    func title(of item: ScreenElement) -> String? {
        let raw = item.title ?? item.label
        guard let raw, !raw.isEmpty else { return nil }
        return Self.stripShortcutSuffix(raw)
    }

    func isEnabled(_ item: ScreenElement) -> Bool {
        item.isEnabled
    }

    func isBlockedControl(_ item: ScreenElement) -> Bool {
        UnverifiedUndoPolicy.isHistoryControl(item) || SurfaceClassifier.isSecureTextField(item)
    }

    func press(_ item: ScreenElement, under menu: ScreenElement, in window: WindowsWindowObservation,
               bound: WindowsMenuChildBinding) async -> WindowsMenuCommand.PressAnswer {
        guard isAuthorized() else { return .refused }
        return await reader.pressBoundMenuChild(item, of: menu, within: window.captureIdentity, bound: bound)
    }

    /// Removes trailing Windows menu accelerator hints (`"\tCtrl+F"`, `"\tF11"`).
    private static func stripShortcutSuffix(_ title: String) -> String {
        if let tab = title.firstIndex(of: "\t") {
            return String(title[..<tab]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
