import CWinUIA
import Foundation
import WinSDK
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// Safe closed-menu command lookup and invocation adapter for Windows UIA
/// (equivalent to macOS `AXMenuCommand`).
///
/// Enforces verified window scope, process identity, foreground focus,
/// cancellation/stop fence, and explicit host authorization before every
/// menu expansion or press. Fails closed on ambiguity, focus loss, scope
/// mismatch, authorization failure, or cancellation — zero blind navigation.
public struct WindowsMenuCommand: MenuCommandPressing, Sendable {
    private let reader: WindowsAccessibilityReader
    private let hostPolicy: WindowsInputHostPolicy
    private let isActive: @Sendable () -> Bool

    public init(
        reader: WindowsAccessibilityReader = WindowsAccessibilityReader(),
        hostPolicy: WindowsInputHostPolicy? = nil,
        isActive: @escaping @Sendable () -> Bool = { true }
    ) {
        self.reader = reader
        self.hostPolicy = hostPolicy ?? reader.inputHostPolicy
        self.isActive = isActive
    }

    public func pressMenuItem(titledAnyOf titles: [String], in app: AppRef, timeout: Duration) async -> MenuCommandOutcome {
        guard !Task.isCancelled, isActive(), app.pid > 0, !titles.isEmpty else { return .notPressed }
        guard !reader.ownProcessIDs.contains(app.pid),
              !KnownApplications.isPasswordManager(app.bundleID, name: app.name) else {
            return .notPressed
        }

        let seconds = Self.boundedSeconds(timeout)
        let started = ContinuousClock.now
        let deadline = started.advanced(by: .milliseconds(Int((seconds * 1000).rounded())))
        let bar = UIAWindowsCommandMenuBar(
            app: app,
            reader: reader,
            hostPolicy: hostPolicy,
            isActive: isActive
        )
        let outcome = await Self.press(
            titles: titles,
            in: bar,
            isCancelled: { Task.isCancelled || !isActive() },
            isPastDeadline: { ContinuousClock.now >= deadline }
        )

        let elapsed = started.duration(to: ContinuousClock.now)
        let milliseconds = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        WindowsTrace.log(
            "menu command pid=\(app.pid) outcome=\(outcome.result.rawValue) reason=\(outcome.reason.rawValue) "
                + "menus=\(outcome.menusRead) items=\(outcome.itemsRead) matched=\(outcome.matchedCount) "
                + "limit=\(Int((seconds * 1000).rounded()))ms took=\(String(format: "%.0f", milliseconds))ms"
        )
        return outcome.result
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
        var requiredExpand: Bool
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
        guard !isCancelled() else { return Search(result: .notPressed, reason: .cancelled) }
        guard bar.isAuthorized() else { return Search(result: .notPressed, reason: .unauthorized) }
        guard let initialWindow = bar.verifyForegroundWindow() else {
            return Search(result: .notPressed, reason: .scopeMismatch)
        }
        guard !isPastDeadline() else { return Search(result: .notPressed, reason: .timedOut) }

        guard let topMenus = await bar.topMenus(in: initialWindow), !topMenus.isEmpty else {
            return Search(result: .notPressed, reason: .noMenuBar)
        }

        var search = Search(result: .notPressed, reason: .notFound)
        var candidates: [Candidate<Bar.Element>] = []
        var sawDisabled = false

        for topMenu in topMenus {
            guard !isCancelled() else {
                search.reason = .cancelled
                return search
            }
            guard !isPastDeadline() else {
                search.reason = .timedOut
                return search
            }
            guard bar.verifyForegroundWindow() == initialWindow else {
                search.reason = .focusLost
                return search
            }

            var items = await bar.directItems(of: topMenu, in: initialWindow) ?? []
            var expanded = false

            if items.isEmpty, bar.canExpand(topMenu) {
                guard !isCancelled() else {
                    search.reason = .cancelled
                    return search
                }
                guard !isPastDeadline() else {
                    search.reason = .timedOut
                    return search
                }
                guard bar.isAuthorized() else {
                    search.reason = .unauthorized
                    return search
                }
                guard bar.verifyForegroundWindow() == initialWindow else {
                    search.reason = .focusLost
                    return search
                }

                guard await bar.expand(topMenu) else { continue }
                expanded = true

                // Re-verify cancellation and focus immediately after expanding.
                if isCancelled() {
                    await bar.collapse(topMenu)
                    search.reason = .cancelled
                    return search
                }
                if bar.verifyForegroundWindow() != initialWindow {
                    await bar.collapse(topMenu)
                    search.reason = .focusLost
                    return search
                }
                items = await bar.directItems(of: topMenu, in: initialWindow) ?? []
            }

            search.menusRead += 1

            for item in items {
                if isCancelled() {
                    if expanded { await bar.collapse(topMenu) }
                    search.reason = .cancelled
                    return search
                }
                if isPastDeadline() {
                    if expanded { await bar.collapse(topMenu) }
                    search.reason = .timedOut
                    return search
                }
                search.itemsRead += 1
                guard let title = bar.title(of: item) else { continue }
                let normalized = ScreenIntentResolver.normalizedName(title)
                guard wanted.contains(normalized) else { continue }
                guard !bar.isBlockedControl(item) else { continue }
                guard bar.isEnabled(item) else {
                    sawDisabled = true
                    continue
                }
                candidates.append(Candidate(topMenu: topMenu, item: item, requiredExpand: expanded))
                if candidates.count > 1 {
                    if expanded { await bar.collapse(topMenu) }
                    search.matchedCount = candidates.count
                    search.reason = .ambiguous
                    return search
                }
            }

            if expanded {
                await bar.collapse(topMenu)
            }
        }

        search.matchedCount = candidates.count
        guard let only = candidates.first else {
            search.reason = sawDisabled ? .disabled : .notFound
            return search
        }
        guard candidates.count == 1 else {
            search.reason = .ambiguous
            return search
        }

        // Final fence immediately before invoking the unique candidate.
        guard !isCancelled() else {
            search.reason = .cancelled
            return search
        }
        guard !isPastDeadline() else {
            search.reason = .timedOut
            return search
        }
        guard bar.isAuthorized() else {
            search.reason = .unauthorized
            return search
        }
        guard bar.verifyForegroundWindow() == initialWindow else {
            search.reason = .focusLost
            return search
        }

        if only.requiredExpand {
            guard await bar.expand(only.topMenu) else {
                search.reason = .refused
                return search
            }
            if isCancelled() {
                await bar.collapse(only.topMenu)
                search.reason = .cancelled
                return search
            }
            if bar.verifyForegroundWindow() != initialWindow {
                await bar.collapse(only.topMenu)
                search.reason = .focusLost
                return search
            }
            if !bar.isAuthorized() {
                await bar.collapse(only.topMenu)
                search.reason = .unauthorized
                return search
            }
        }

        willPress()
        switch await bar.press(only.item) {
        case .done:
            search.result = .pressed
            search.reason = .pressed
        case .refused:
            if only.requiredExpand { await bar.collapse(only.topMenu) }
            search.result = .notPressed
            search.reason = .refused
        case .unclear:
            search.result = .unconfirmed
            search.reason = .unclear
        }
        return search
    }
}

/// Menu bar abstraction for `WindowsMenuCommand` (live UIA or deterministic test double).
protocol WindowsCommandMenuBar: Sendable {
    associatedtype Element: Sendable
    func isAuthorized() -> Bool
    func verifyForegroundWindow() -> WindowsWindowObservation?
    func topMenus(in window: WindowsWindowObservation) async -> [Element]?
    func directItems(of topMenu: Element, in window: WindowsWindowObservation) async -> [Element]?
    func canExpand(_ topMenu: Element) -> Bool
    func expand(_ topMenu: Element) async -> Bool
    func collapse(_ topMenu: Element) async
    func title(of item: Element) -> String?
    func isEnabled(_ item: Element) -> Bool
    func isBlockedControl(_ item: Element) -> Bool
    func press(_ item: Element) async -> WindowsMenuCommand.PressAnswer
}

/// Live Windows UIA implementation backed by `WindowsAccessibilityReader`,
/// Win32 foreground verification, and `WindowsInputHostPolicy`.
private struct UIAWindowsCommandMenuBar: WindowsCommandMenuBar {
    let app: AppRef
    let reader: WindowsAccessibilityReader
    let hostPolicy: WindowsInputHostPolicy
    let isActive: @Sendable () -> Bool

    func isAuthorized() -> Bool {
        guard !Task.isCancelled, isActive() else { return false }
        return (try? hostPolicy.authorize(pointer: false)) != nil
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
            selectedWindow: window.token
        ) else {
            return nil
        }
        let menuBars = snapshot.elements.filter { $0.role == .menuBar || $0.rawRole == "AXMenuBar" }
        guard !menuBars.isEmpty else { return nil }
        let barIDs = Set(menuBars.map(\.id))
        let topLevel = snapshot.elements.filter { element in
            guard element.role == .menuItem || element.role == .menu else { return false }
            guard let parent = element.parent else { return false }
            return barIDs.contains(parent)
        }
        return topLevel.isEmpty ? nil : topLevel
    }

    func directItems(of topMenu: ScreenElement, in window: WindowsWindowObservation) async -> [ScreenElement]? {
        guard let snapshot = try? await reader.snapshot(
            AccessibilityQuery(app: app, maxElements: 240, maxDepth: 6, interactiveOnly: false, includeOffscreen: false),
            selectedWindow: window.token
        ) else {
            return nil
        }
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
        topMenu.isEnabled && topMenu.actions.contains("AXExpand")
    }

    func expand(_ topMenu: ScreenElement) async -> Bool {
        guard isAuthorized() else { return false }
        do {
            try await reader.perform("AXExpand", on: topMenu.id)
            return true
        } catch {
            return false
        }
    }

    func collapse(_ topMenu: ScreenElement) async {
        guard (try? hostPolicy.authorize(pointer: false)) != nil else { return }
        try? await reader.perform("AXCollapse", on: topMenu.id)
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

    func press(_ item: ScreenElement) async -> WindowsMenuCommand.PressAnswer {
        guard isAuthorized() else { return .refused }
        do {
            try await reader.perform("AXPress", on: item.id)
            return .done
        } catch AccessibilityActionError.unconfirmed {
            return .unclear
        } catch {
            return .refused
        }
    }

    /// Removes trailing Windows menu accelerator hints (`"\tCtrl+F"`, `"\tF11"`).
    private static func stripShortcutSuffix(_ title: String) -> String {
        if let tab = title.firstIndex(of: "\t") {
            return String(title[..<tab]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
