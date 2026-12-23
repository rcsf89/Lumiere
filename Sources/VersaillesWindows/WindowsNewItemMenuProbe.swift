import Foundation
import WinSDK
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// Safe read-only UIA probe for the "new item" (`Ctrl+N`) menu command on Windows
/// (equivalent to macOS `AXNewItemMenuProbe`, conforming to `NewItemMenuProbing`).
///
/// Verifies process identity, foreground window scope, and cancellation before
/// probing. Reads only exposed UIA menu-bar attributes within a bounded timeout;
/// never opens closed menus, never injects input, and never logs menu item titles.
public struct WindowsNewItemMenuProbe: NewItemMenuProbing, Sendable {
    private let reader: WindowsAccessibilityReader
    private let isActive: @Sendable () -> Bool

    public init(
        reader: WindowsAccessibilityReader = WindowsAccessibilityReader(),
        isActive: @escaping @Sendable () -> Bool = { true }
    ) {
        self.reader = reader
        self.isActive = isActive
    }

    public func commandNMenuItemTitle(in app: AppRef, timeout: Duration) async -> String? {
        guard !Task.isCancelled, isActive(), app.pid > 0 else { return nil }
        guard !reader.ownProcessIDs.contains(app.pid),
              !KnownApplications.isPasswordManager(app.bundleID, name: app.name) else {
            return nil
        }

        let seconds = Self.boundedSeconds(timeout)
        let started = ContinuousClock.now
        let deadline = started.advanced(by: .milliseconds(Int((seconds * 1000).rounded())))
        let source = UIAWindowsNewItemMenuSource(app: app, reader: reader)
        let outcome = await Self.probe(
            in: source,
            isCancelled: { Task.isCancelled || !isActive() },
            isPastDeadline: { ContinuousClock.now >= deadline }
        )

        let elapsed = started.duration(to: ContinuousClock.now)
        let milliseconds = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        WindowsTrace.log(
            "newItem menu probe pid=\(app.pid) result=\(outcome.result.rawValue) "
                + "menus=\(outcome.menusRead) items=\(outcome.itemsRead) "
                + "limit=\(Int((seconds * 1000).rounded()))ms took=\(String(format: "%.0f", milliseconds))ms"
        )
        return outcome.title
    }

    /// Clamps timeout to `[10ms, 200ms]`, matching `AXNewItemMenuProbe.boundedSeconds`.
    static func boundedSeconds(_ timeout: Duration) -> Double {
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        return max(0.01, min(0.2, seconds))
    }

    // MARK: - Pure Probing Logic (testable without live UIA)

    /// Minimal read-only facts of a direct menu item.
    struct MenuItemFacts: Equatable, Sendable {
        var title: String?
        var acceleratorText: String?
    }

    /// Outcome of one probe (for diagnostics and tests).
    struct ReadOutcome: Equatable, Sendable {
        enum Result: String, Sendable {
            case found
            case notFound
            case noMenuBar
            case scopeMismatch
            case cancelled
            case timedOut
        }

        var result: Result
        var title: String?
        var menusRead = 0
        var itemsRead = 0
    }

    /// Top-menu order prioritizing "File" / "Ficheiro" / "Arquivo" first, then remaining menus left to right.
    static func menuReadingOrder(topMenuTitles: [String?]) -> [Int] {
        guard !topMenuTitles.isEmpty else { return [] }
        let fileNames: Set<String> = ["file", "ficheiro", "arquivo"]
        var prioritized: [Int] = []
        var rest: [Int] = []
        for (index, rawTitle) in topMenuTitles.enumerated() {
            let normalized = rawTitle.map(ScreenIntentResolver.normalizedName) ?? ""
            if fileNames.contains(normalized) {
                prioritized.append(index)
            } else {
                rest.append(index)
            }
        }
        return prioritized + rest
    }

    /// True when `text` represents `Ctrl+N` alone (not `Ctrl+Shift+N`, `Ctrl+Alt+N`, etc.).
    static func isCtrlNShortcut(_ text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        let candidate: String
        if let tab = text.firstIndex(of: "\t") {
            candidate = String(text[text.index(after: tab)...])
        } else {
            candidate = text
        }
        let cleaned = candidate
            .lowercased()
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Split on whitespace/commas to inspect individual shortcut chords.
        let tokens = cleaned.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" })
        for token in tokens {
            let parts = token.split(separator: "+").map { String($0) }
            guard parts.count == 2 else { continue }
            let modifier = parts[0]
            let key = parts[1]
            if (modifier == "ctrl" || modifier == "control") && key == "n" {
                return true
            }
        }
        return false
    }

    /// Strips any trailing shortcut annotation (`"\tCtrl+N"`, `" (Ctrl+N)"`) from a menu item title.
    static func cleanTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var text = raw
        if let tab = text.firstIndex(of: "\t") {
            text = String(text[..<tab])
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["(Ctrl+N)", "(Control+N)", "(ctrl+n)", "(control+n)"] {
            if text.hasSuffix(suffix) {
                text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text.isEmpty ? nil : text
    }

    static func probe<Source: WindowsNewItemMenuSource>(
        in source: Source,
        isCancelled: @Sendable () -> Bool,
        isPastDeadline: @Sendable () -> Bool
    ) async -> ReadOutcome {
        guard !isCancelled() else { return ReadOutcome(result: .cancelled) }
        guard let initialWindow = source.verifyForegroundWindow() else {
            return ReadOutcome(result: .scopeMismatch)
        }
        guard !isPastDeadline() else { return ReadOutcome(result: .timedOut) }

        guard let topMenus = await source.topMenus(in: initialWindow), !topMenus.isEmpty else {
            return ReadOutcome(result: .noMenuBar)
        }

        let order = menuReadingOrder(topMenuTitles: topMenus.map { source.title(of: $0) })
        var outcome = ReadOutcome(result: .notFound)

        for index in order {
            guard !isCancelled() else {
                outcome.result = .cancelled
                return outcome
            }
            guard !isPastDeadline() else {
                outcome.result = .timedOut
                return outcome
            }
            guard source.verifyForegroundWindow() == initialWindow else {
                outcome.result = .scopeMismatch
                return outcome
            }

            guard let items = await source.directItems(of: topMenus[index], in: initialWindow) else { continue }
            outcome.menusRead += 1
            for item in items {
                guard !isCancelled() else {
                    outcome.result = .cancelled
                    return outcome
                }
                guard !isPastDeadline() else {
                    outcome.result = .timedOut
                    return outcome
                }
                outcome.itemsRead += 1
                guard let facts = source.facts(of: item) else { continue }
                if isCtrlNShortcut(facts.acceleratorText) || isCtrlNShortcut(facts.title) {
                    guard let cleaned = cleanTitle(facts.title) else { continue }
                    outcome.result = .found
                    outcome.title = cleaned
                    return outcome
                }
            }
        }
        return outcome
    }
}

/// Read-only menu bar source for `WindowsNewItemMenuProbe`.
protocol WindowsNewItemMenuSource: Sendable {
    associatedtype Element: Sendable
    func verifyForegroundWindow() -> WindowsWindowObservation?
    func topMenus(in window: WindowsWindowObservation) async -> [Element]?
    func title(of topMenu: Element) -> String?
    func directItems(of topMenu: Element, in window: WindowsWindowObservation) async -> [Element]?
    func facts(of item: Element) -> WindowsNewItemMenuProbe.MenuItemFacts?
}

/// Live Windows UIA read-only menu source.
private struct UIAWindowsNewItemMenuSource: WindowsNewItemMenuSource {
    let app: AppRef
    let reader: WindowsAccessibilityReader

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
            AccessibilityQuery(app: app, maxElements: 180, maxDepth: 5, interactiveOnly: false, includeOffscreen: false),
            selectedWindow: window.token
        ) else {
            return nil
        }
        let menuBars = snapshot.elements.filter { $0.role == .menuBar || $0.rawRole == "AXMenuBar" }
        guard !menuBars.isEmpty else { return nil }
        let barIDs = Set(menuBars.map(\.id))
        let menus = snapshot.elements.filter { element in
            (element.role == .menuItem || element.role == .menu) && element.parent.map(barIDs.contains) == true
        }
        return menus.isEmpty ? nil : menus
    }

    func title(of topMenu: ScreenElement) -> String? {
        topMenu.title ?? topMenu.label
    }

    func directItems(of topMenu: ScreenElement, in window: WindowsWindowObservation) async -> [ScreenElement]? {
        guard let snapshot = try? await reader.snapshot(
            AccessibilityQuery(app: app, maxElements: 220, maxDepth: 6, interactiveOnly: false, includeOffscreen: false),
            selectedWindow: window.token
        ) else {
            return nil
        }
        var directParents: Set<ElementID> = [topMenu.id]
        for element in snapshot.elements where element.parent == topMenu.id && element.role == .menu {
            directParents.insert(element.id)
        }
        let items = snapshot.elements.filter { element in
            element.role == .menuItem && element.parent.map(directParents.contains) == true
        }
        return items
    }

    func facts(of item: ScreenElement) -> WindowsNewItemMenuProbe.MenuItemFacts? {
        guard !SurfaceClassifier.isSecureTextField(item) else { return nil }
        return WindowsNewItemMenuProbe.MenuItemFacts(
            title: item.title ?? item.label,
            acceleratorText: item.help ?? item.value
        )
    }
}
