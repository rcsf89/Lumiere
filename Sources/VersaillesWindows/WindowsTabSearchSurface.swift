import CWinUIA
import Foundation
import WinSDK
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

/// Native Chromium tab search surface adapter for Windows (equivalent to macOS
/// `AXTabSearchSurface`, conforming to `VersaillesRuntime.TabSearchSurface`).
///
/// Enforces verified browser process identity, foreground window scope pinning,
/// secure-field exclusion, cancellation/stop fence, and explicit host
/// authorization before any input primitive is dispatched.
public final class WindowsTabSearchSurface: TabSearchSurface, @unchecked Sendable {
    private let backend: any WindowsTabSearchBackend
    private let isActive: @Sendable () -> Bool
    private let lock = NSLock()
    /// Pinned window observation established on the first verified read for a browser session.
    private var pinnedScope: (pid: Int32, observation: WindowsWindowObservation)?

    public convenience init(
        reader: WindowsAccessibilityReader = WindowsAccessibilityReader(),
        input: any InputDriver = WindowsInputDriver(),
        hostPolicy: WindowsInputHostPolicy? = nil,
        isActive: @escaping @Sendable () -> Bool = { true }
    ) {
        self.init(
            backend: LiveWindowsTabSearchBackend(
                reader: reader,
                input: input,
                hostPolicy: hostPolicy ?? reader.inputHostPolicy
            ),
            isActive: isActive
        )
    }

    init(backend: any WindowsTabSearchBackend, isActive: @escaping @Sendable () -> Bool = { true }) {
        self.backend = backend
        self.isActive = isActive
    }

    /// Resets the pinned window scope between independent tab search runs.
    public func resetScope() {
        lock.withLock { pinnedScope = nil }
    }

    public func isInFront(_ app: AppRef) async -> Bool {
        guard !Task.isCancelled, isActive() else { return false }
        return verifiedObservation(for: app) != nil
    }

    public func focus(in app: AppRef) async -> TabSearchFocus? {
        guard !Task.isCancelled, isActive(), let obs = verifiedObservation(for: app) else { return nil }
        guard let focused = await backend.focusedElement(in: app, window: obs) else { return nil }
        guard !Task.isCancelled, isActive(), verifiedObservation(for: app) == obs else { return nil }
        return focused
    }

    public func rows(listedWith field: TabSearchFocus, in app: AppRef) async -> [String]? {
        guard !Task.isCancelled, isActive(), let obs = verifiedObservation(for: app) else { return nil }
        guard let currentFocus = await backend.focusedElement(in: app, window: obs),
              currentFocus.id == field.id else {
            return nil
        }
        guard let rows = await backend.rows(listedWith: field, in: app, window: obs) else { return nil }
        // Re-verify scope and focus after reading rows to prevent racing a window switch.
        guard !Task.isCancelled, isActive(),
              verifiedObservation(for: app) == obs,
              await backend.focusedElement(in: app, window: obs)?.id == field.id else {
            return nil
        }
        return rows
    }

    public func windowTitle(of app: AppRef) async -> String? {
        guard !Task.isCancelled, isActive(), let obs = verifiedObservation(for: app) else { return nil }
        return backend.windowTitle(of: obs)
    }

    public func send(_ primitive: InputPrimitive) async throws {
        try Task.checkCancellation()
        guard isActive() else { throw CancellationError() }
        let pinned = lock.withLock { pinnedScope }
        guard let pinned else { throw InputDispatchRefusal.windowChanged }
        guard let current = backend.foregroundWindowObservation(for: pinned.pid),
              current == pinned.observation else {
            throw InputDispatchRefusal.windowChanged
        }
        try backend.authorizeInput()
        try Task.checkCancellation()
        guard isActive() else { throw CancellationError() }
        try await backend.send(primitive)
    }

    /// Verifies that `app` is an external browser, foreground, visible, non-iconic,
    /// matches `ActionWindowContext.current` if active, and matches any pinned window
    /// for this search.
    private func verifiedObservation(for app: AppRef) -> WindowsWindowObservation? {
        guard app.pid > 0,
              !backend.isOwnProcess(app.pid),
              Self.isVerifiedBrowser(app),
              !KnownApplications.isPasswordManager(app.bundleID, name: app.name) else {
            return nil
        }
        guard let current = backend.foregroundWindowObservation(for: app.pid) else { return nil }
        return lock.withLock {
            if let pinned = pinnedScope {
                if pinned.pid == app.pid {
                    return pinned.observation == current ? current : nil
                }
                // A different browser PID started a new search; adopt only if explicitly foreground.
                pinnedScope = (pid: app.pid, observation: current)
                return current
            }
            pinnedScope = (pid: app.pid, observation: current)
            return current
        }
    }

    static func isVerifiedBrowser(_ app: AppRef) -> Bool {
        if KnownApplications.isBrowser(app.bundleID) { return true }
        let stem = executableStem(ofPath: app.name).lowercased()
        let browserStems: Set<String> = [
            "chrome", "msedge", "brave", "vivaldi", "opera", "arc", "chromium", "thorium", "ungoogled-chromium",
        ]
        return browserStems.contains(stem)
    }

    /// Determines whether an element resides inside a web page rather than the
    /// browser's own chrome or internal WebUI (`chrome://tab-search.top-chrome/`).
    static func isElementInWebPage(_ element: ScreenElement, elementsByID: [ElementID: ScreenElement]) -> Bool {
        var currentID = element.parent
        for _ in 0..<60 {
            guard let id = currentID, let ancestor = elementsByID[id] else { return false }
            if ancestor.rawRole == "AXWebArea" {
                guard let rawURL = ancestor.value, !rawURL.isEmpty,
                      let scheme = URL(string: rawURL)?.scheme?.lowercased() else {
                    // A web area with no address is treated conservatively as a page (matching AXTabSearchSurface).
                    return true
                }
                return ["http", "https", "file", "data", "blob", "about"].contains(scheme)
            }
            currentID = ancestor.parent
        }
        return false
    }

    /// Extracts visible tab-search result row titles listed alongside `field` in a
    /// verified UIA snapshot. Supports both sibling `AXStaticText` nodes (matching
    /// macOS `AXTabSearchSurface`) and Chromium Windows UIA list/menu/button items
    /// inside the same parent container.
    static func extractRows(listedWith field: TabSearchFocus, from snapshot: AccessibilitySnapshot) -> [String]? {
        let fieldID = ElementID(rawValue: field.id)
        guard let fieldElement = snapshot.elements.first(where: { $0.id == fieldID }),
              let parentID = fieldElement.parent else {
            return nil
        }

        let siblings = snapshot.elements.filter { $0.parent == parentID }
        guard let place = siblings.firstIndex(where: { $0.id == fieldID }) else { return nil }
        let trailingSiblings = siblings[(place + 1)...]

        // 1. Direct sibling static text rows (exact parity with AXTabSearchSurface).
        let staticTextRows = trailingSiblings.compactMap { row -> String? in
            guard row.rawRole == "AXStaticText" || row.role == .staticText,
                  !SurfaceClassifier.isSecureTextField(row) else {
                return nil
            }
            let title = (row.title ?? row.label)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.flatMap { $0.isEmpty ? nil : $0 }
        }
        if !staticTextRows.isEmpty {
            return staticTextRows
        }

        // 2. Chromium Windows UIA tab search often nests result rows inside a sibling list/group container.
        let containerIDs = Set(trailingSiblings.map(\.id))
        let nestedRows = snapshot.elements.compactMap { element -> String? in
            guard let parent = element.parent, containerIDs.contains(parent),
                  !SurfaceClassifier.isSecureTextField(element),
                  [.menuItem, .button, .staticText, .tab, .row, .cell].contains(element.role) else {
                return nil
            }
            let title = (element.title ?? element.label)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.flatMap { $0.isEmpty ? nil : $0 }
        }
        return nestedRows
    }
}

/// Testable backend seam for `WindowsTabSearchSurface`.
protocol WindowsTabSearchBackend: Sendable {
    func isOwnProcess(_ pid: Int32) -> Bool
    func foregroundWindowObservation(for pid: Int32) -> WindowsWindowObservation?
    func windowTitle(of window: WindowsWindowObservation) -> String?
    func focusedElement(in app: AppRef, window: WindowsWindowObservation) async -> TabSearchFocus?
    func rows(listedWith field: TabSearchFocus, in app: AppRef, window: WindowsWindowObservation) async -> [String]?
    func authorizeInput() throws
    func send(_ primitive: InputPrimitive) async throws
}

/// Live Windows UIA + Win32 + `WindowsInputDriver` backend.
private struct LiveWindowsTabSearchBackend: WindowsTabSearchBackend {
    let reader: WindowsAccessibilityReader
    let input: any InputDriver
    let hostPolicy: WindowsInputHostPolicy

    func isOwnProcess(_ pid: Int32) -> Bool {
        reader.ownProcessIDs.contains(pid)
    }

    func foregroundWindowObservation(for pid: Int32) -> WindowsWindowObservation? {
        guard let window = foregroundWindow(),
              window.isVisible,
              !IsIconic(window.handle),
              window.pid == pid,
              window.frame.size.width > 0,
              window.frame.size.height > 0 else {
            return nil
        }
        let obs = WindowsWindowObservation(
            pid: window.pid,
            token: handleValue(window.handle),
            frame: window.frame
        )
        if let evidence = ActionWindowContext.current {
            guard obs.captureIdentity == evidence.identity else { return nil }
        }
        return obs
    }

    func windowTitle(of window: WindowsWindowObservation) -> String? {
        guard let current = foregroundWindow(),
              handleValue(current.handle) == window.token,
              current.pid == window.pid else {
            return nil
        }
        return current.title.isEmpty ? nil : current.title
    }

    func focusedElement(in app: AppRef, window: WindowsWindowObservation) async -> TabSearchFocus? {
        guard let focused = try? await reader.focusedElementNow(in: app) else { return nil }
        guard !SurfaceClassifier.isSecureTextField(focused),
              !WrittenFieldReading.isSecure(rawRole: focused.rawRole, subrole: focused.subrole) else {
            return nil
        }
        guard let snapshot = try? await reader.snapshot(
            AccessibilityQuery(app: app, maxElements: 200, maxDepth: 10, interactiveOnly: false, includeOffscreen: false),
            selectedWindow: window.token
        ) else {
            return nil
        }
        // Confirm the focused element belongs to this verified window's tree.
        guard snapshot.windowCaptureIdentity == window.captureIdentity else { return nil }
        var byID: [ElementID: ScreenElement] = [:]
        for element in snapshot.elements {
            guard byID.updateValue(element, forKey: element.id) == nil else { return nil }
        }
        guard let treeFocused = byID[focused.id], treeFocused.isFocused,
              !SurfaceClassifier.isSecureTextField(treeFocused),
              !WrittenFieldReading.isSecure(rawRole: treeFocused.rawRole, subrole: treeFocused.subrole)
        else { return nil }
        let names = [treeFocused.title, treeFocused.placeholder, treeFocused.label, treeFocused.help]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let inPage = WindowsTabSearchSurface.isElementInWebPage(treeFocused, elementsByID: byID)
        return TabSearchFocus(id: treeFocused.id.rawValue, rawRole: treeFocused.rawRole, names: names, isInPage: inPage)
    }

    func rows(listedWith field: TabSearchFocus, in app: AppRef, window: WindowsWindowObservation) async -> [String]? {
        guard let snapshot = try? await reader.snapshot(
            AccessibilityQuery(app: app, maxElements: 240, maxDepth: 10, interactiveOnly: false, includeOffscreen: false),
            selectedWindow: window.token
        ) else {
            return nil
        }
        return WindowsTabSearchSurface.extractRows(listedWith: field, from: snapshot)
    }

    func authorizeInput() throws {
        try hostPolicy.authorize(pointer: false)
    }

    func send(_ primitive: InputPrimitive) async throws {
        try await input.execute(primitive)
    }
}
