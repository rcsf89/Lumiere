import Foundation
import WinSDK
import LumiereCore
import LumierePlatform
import CWinNative
import CWinUIA

/// UI Automation reader on Windows, over the CWinUIA COM bridge.
///
/// Element ids are UIA runtime ids joined with commas, stable for the
/// element's lifetime, so `pin` re-resolves the same element and checks it
/// with `ElementIdentity` exactly like the macOS reader. Roles and subroles
/// are given by the names macOS uses (`AXWebArea`, `AXSecureTextField`...):
/// the portable code reads tabs, pages, dialogs and secret fields by them.
/// `changes(for:)` is backed by the CWinUIA WinEvent watcher.
public final class WindowsAccessibilityReader: AccessibilityReader, @unchecked Sendable {
    private struct ElementJSON: Decodable {
        var id: String
        var name: String
        var role: String
        var rect: [Double]?
        var enabled: Bool
        var focusable: Bool
        var focused: Bool
        var offscreen: Bool
        var password: Bool
        var value: String?
        var depth: Int
        var parent: Int?
        var pid: Int
        var className: String
        var help: String?
        var selected: Bool?
        var actions: [String]?
        var framework: String
        var automationID: String
        /// The root of a web page; `value` is its address.
        var web: Bool
        var dialog: Bool
        var scrolls: Bool
        var multiline: Bool
        var toggle: Int?
        /// Value, minimum and maximum.
        var range: [Double]?

        enum CodingKeys: String, CodingKey {
            case id, name, role, rect, enabled, focusable, focused, offscreen, password, value, depth, parent, pid
            case help, selected, actions, framework, web, dialog, scrolls, multiline, toggle, range
            case automationID = "automation_id"
            case className = "class_name"
        }
    }

    private struct SnapshotJSON: Decodable {
        var truncated: Bool
        var offscreenLeftOut: Bool
        var focusedId: String?
        var elements: [ElementJSON]

        enum CodingKeys: String, CodingKey {
            case truncated, elements
            case offscreenLeftOut = "offscreen_left_out"
            case focusedId = "focused_id"
        }
    }

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let includeConsoleHostsAsOwn: Bool
    private let requireWindowScopedSnapshots: Bool
    public let inputHostPolicy: WindowsInputHostPolicy
    private let mutationAllowed: @Sendable () -> Bool
    private let pinReadLane: WindowsSnapshotReadLane
    private let lookupPinnedElement: @Sendable (String) -> String?

    // The native bridge borrows this receiver only for a synchronous call;
    // no callback outlives the surrounding withExtendedLifetime.
    private static let checkMutation: lumiere_uia_mutation_check = { context in
        guard let context else { return 0 }
        let reader = Unmanaged<WindowsAccessibilityReader>.fromOpaque(context).takeUnretainedValue()
        // C++ may have blocked resolving a provider or pattern. This callback is
        // synchronous on the original action thread, immediately before dispatch.
        return finalMutationPermitted(stillAllowed: reader.mutationAllowed) {
            try WindowsInteractiveDesktop.requireCurrent()
            try reader.inputHostPolicy.authorize(pointer: false)
        } ? 1 : 0
    }

    static func finalMutationPermitted(stillAllowed: () -> Bool, verifyBoundary: () throws -> Void) -> Bool {
        guard stillAllowed() else { return false }
        do { try verifyBoundary() } catch { return false }
        // A stop while the native host answered must not grant an old permit.
        return stillAllowed()
    }

    private func checkedDispatch(_ body: (UnsafeMutableRawPointer) -> Int32) throws -> Int32 {
        let result = withExtendedLifetime(self) { body(Unmanaged.passUnretained(self).toOpaque()) }
        if result == 4 { throw CancellationError() }
        return result
    }

    /// Every pid whose windows count as the agent's own UI: this process,
    /// the console host that owns our terminal window (Windows
    /// Terminal/conhost — typing the agent's commands there would feed the
    /// shell running it), and the parent shell.
    ///
    /// `includeConsoleHostsAsOwn: false` narrows this to just this process —
    /// the desktop app (`LumiereWinApp`) uses that so user terminals are
    /// not mistaken for the agent's own UI, while the CLI keeps the full
    /// own-console protection.
    public let ownProcessIDs: Set<Int32>

    public convenience init(includeConsoleHostsAsOwn: Bool = true, requireWindowScopedSnapshots: Bool = false,
                            inputHostPolicy: WindowsInputHostPolicy = .requiresHost,
                            mutationAllowed: @escaping @Sendable () -> Bool = { true }) {
        self.init(includeConsoleHostsAsOwn: includeConsoleHostsAsOwn,
                  requireWindowScopedSnapshots: requireWindowScopedSnapshots,
                  inputHostPolicy: inputHostPolicy, mutationAllowed: mutationAllowed,
                  pinReadLane: .shared, lookupPinnedElement: { id in
                      WindowsAccessibilityReader.string(from: lumiere_uia_element_by_runtime_id(id))
                  })
    }

    // Internal seam for a synthetic runtime-ID provider; production always
    // uses the same process-wide lane and the native UIA bridge.
    init(includeConsoleHostsAsOwn: Bool, requireWindowScopedSnapshots: Bool = false,
         inputHostPolicy: WindowsInputHostPolicy = .requiresHost,
         mutationAllowed: @escaping @Sendable () -> Bool = { true },
         pinReadLane: WindowsSnapshotReadLane,
         lookupPinnedElement: @escaping @Sendable (String) -> String?) {
        self.pinReadLane = pinReadLane
        self.lookupPinnedElement = lookupPinnedElement
        self.mutationAllowed = mutationAllowed
        self.inputHostPolicy = inputHostPolicy
        self.includeConsoleHostsAsOwn = includeConsoleHostsAsOwn
        self.requireWindowScopedSnapshots = requireWindowScopedSnapshots
        self.ownProcessIDs = includeConsoleHostsAsOwn
            ? Self.computeOwnProcessIDs()
            : [ProcessInfo.processInfo.processIdentifier]
    }

    private static func computeOwnProcessIDs() -> Set<Int32> {
        var pids: Set<Int32> = [ProcessInfo.processInfo.processIdentifier]
        if let host = consoleHostPID() { pids.insert(host) }
        // Walk the whole ancestor chain (shell -> terminal -> ... -> this
        // process): a CLI launched from a VS Code integrated terminal has
        // Code.exe as an ancestor, and its terminal is our own surface too.
        var current = ProcessInfo.processInfo.processIdentifier
        for _ in 0..<10 {
            guard let parent = parentPID(of: current), parent > 0, !pids.contains(parent) else { break }
            // Stop at the desktop shell/services: explorer.exe is the usual
            // ancestor of everything, and counting it (or svchost/services
            // above it) would make all of Explorer own UI and unusable.
            if let exe = processExecutableName(pid: parent),
               ["explorer", "sihost", "svchost", "services"].contains(exe.lowercased()) {
                break
            }
            pids.insert(parent)
            current = parent
        }
        return pids
    }

    /// True when the foreground window belongs to this process, its console
    /// host, or its parent shell — input there would go to the agent itself.
    public func isOwnForegroundWindow() -> Bool {
        guard let window = foregroundWindow() else { return false }
        return isOwnWindow(pid: window.pid)
    }

    /// Console hosts are own UI by executable name as well as pid: the
    /// console window handle and the terminal's top-level window can belong
    /// to different processes (OpenConsole vs WindowsTerminal). With
    /// `includeConsoleHostsAsOwn == false` only `ownProcessIDs` counts.
    private func isOwnWindow(pid: Int32) -> Bool {
        if ownProcessIDs.contains(pid) { return true }
        guard includeConsoleHostsAsOwn, let name = processExecutableName(pid: pid) else { return false }
        return ["WindowsTerminal", "conhost", "OpenConsole"].contains(name)
    }

    public func frontmostApplication() async throws -> AppRef? {
        guard let window = foregroundWindow(), !isOwnWindow(pid: window.pid) else { return nil }
        return appRef(pid: window.pid, fallbackName: window.title)
    }

    public func frontmostResolution() async throws -> FrontmostResolution {
        guard let window = foregroundWindow() else { return .unknown }
        let app = appRef(pid: window.pid, fallbackName: window.title)
        return isOwnWindow(pid: window.pid) ? .ownProcess(app) : .external(app)
    }

    public func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
        try await snapshot(query, selectedWindow: nil)
    }

    public func snapshot(_ query: AccessibilityQuery, selectedWindow: Int?) async throws -> AccessibilitySnapshot {
        try await snapshot(query, selectedWindow: selectedWindow, readAllowed: nil)
    }

    /// The local guide pins the foreground window from native admission.
    /// No other windows (including their titles) or screenshots are needed.
    func snapshot(_ query: AccessibilityQuery, selectedWindow: Int?,
                  readAllowed: (@Sendable () -> Bool)?) async throws -> AccessibilitySnapshot {
        try Task.checkCancellation()
        guard readAllowed?() ?? true else { throw CancellationError() }
        let windows = readAllowed != nil ? [foregroundWindow()].compactMap { $0 } : collectWindows()
        let rootWindow: WindowInfo?
        if let selectedWindow {
            guard let app = query.app else { throw LumiereError.invalidInput("A scoped window requires a process.") }
            let candidates = captureCandidates(pid: app.pid, in: windows)
            let token = try WindowsScopeSelection.window(candidates.map { handleValue($0.handle) }, pinned: selectedWindow)
            rootWindow = candidates.first { handleValue($0.handle) == token }
        } else if let app = query.app {
            // Prefer the largest titled window of the process: console-hosted
            // GUI processes also own invisible/internal top-level windows
            // ("Internal Console Management Window") that enumerate first.
            rootWindow = largestVisibleWindow(pid: app.pid)
        } else {
            rootWindow = windows.first(where: { $0.isForeground && $0.isVisible })
            // Own console/terminal in front: report an empty snapshot of our
            // own process (like the macOS reader), never the host shell's
            // tree — the gate treats our own UI as blocked surface.
            if let rootWindow, isOwnWindow(pid: rootWindow.pid) {
                return AccessibilitySnapshot(
                    app: AppRef(bundleID: nil, name: "lumiere-win", pid: ownPID),
                    windowTitle: rootWindow.title,
                    elements: [],
                    capturedAt: Date()
                )
            }
        }
        if let scopedApp = query.app, rootWindow == nil {
            throw LumiereError.invalidInput("no visible window for pid \(scopedApp.pid)")
        }
        let windowIdentity = rootWindow.map {
            WindowCaptureIdentity(pid: $0.pid, token: handleValue($0.handle), frame: $0.frame)
        }
        // Never ask for the whole desktop on the protected agent path just because foreground lookup failed.
        try Self.requireSnapshotWindow(windowIdentity, scoped: requireWindowScopedSnapshots)
        // Keep only value-type window/query arguments on the worker. Never
        // fall back to a desktop read on timeout, cancellation or contention.
        let token = windowIdentity?.token
        let jsonText = try await WindowsSnapshotReadLane.shared.read { () -> String? in
            guard readAllowed?() ?? true else { throw CancellationError() }
            let count = Int32(clamping: max(1, query.maxElements))
            let page = Int32(clamping: max(0, query.maxShownInPage ?? 0))
            let depth = Int32(clamping: max(0, query.maxDepth))
            if let token {
                return Self.string(from: lumiere_uia_snapshot_for_window(
                    UInt(bitPattern: token), count, page, depth,
                    query.interactiveOnly ? 1 : 0, query.includeOffscreen ? 1 : 0
                ))
            }
            return Self.string(from: lumiere_uia_snapshot_desktop(
                count, page, depth, query.interactiveOnly ? 1 : 0, query.includeOffscreen ? 1 : 0
            ))
        }
        guard readAllowed?() ?? true else { throw CancellationError() }
        guard let jsonText, let data = jsonText.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(SnapshotJSON.self, from: data) else {
            // Observation failed: report it instead of an empty snapshot,
            // which would look like a genuinely empty screen to the gate.
            throw LumiereError.system(operation: "uia.snapshot", code: 0)
        }

        var apps: [Int: AppRef] = [:]
        func appForPid(_ pid: Int) -> AppRef {
            if let cached = apps[pid] { return cached }
            let app = processAppRef(pid: Int32(pid))
            apps[pid] = app
            return app
        }

        var elements = decoded.elements.enumerated().map { index, element in
            buildElement(element, id: ElementID(rawValue: element.id), parent: nil, appForPid: appForPid)
        }
        // Second pass: wire parents now that ids are known.
        for (index, element) in decoded.elements.enumerated() {
            if let parent = element.parent, elements.indices.contains(parent) {
                elements[index].parent = elements[parent].id
            }
            _ = index
        }
        if !query.includeOffscreen {
            elements = zip(elements, decoded.elements).filter { !$1.offscreen }.map(\.0)
        }
        if let roles = query.roles {
            elements = elements.filter { roles.contains($0.role) }
        }

        let rootPid = decoded.elements.first?.pid ?? Int(rootWindow?.pid ?? 0)
        let app = query.app ?? appForPid(rootPid)
        var snapshot = AccessibilitySnapshot(
            app: app,
            windowTitle: rootWindow?.title,
            elements: elements,
            capturedAt: Date(),
            truncated: decoded.truncated,
            focusedElement: decoded.focusedId.map(ElementID.init(rawValue:))
        )
        snapshot.offscreenLeftOut = decoded.offscreenLeftOut
        if requireWindowScopedSnapshots, let identity = windowIdentity {
            let current = query.app == nil || readAllowed != nil ? foregroundWindow() : collectWindows().first {
                handleValue($0.handle) == identity.token
            }
            guard identity.pid == app.pid, rootPid == Int(identity.pid), let current,
                  current.isVisible, !IsIconic(current.handle),
                  identity == WindowCaptureIdentity(pid: current.pid, token: handleValue(current.handle), frame: current.frame) else {
                throw WindowsCaptureGate.unavailable
            }
            snapshot.windowCaptureIdentity = identity
        }
        return snapshot
    }

    static func requireSnapshotWindow(_ identity: WindowCaptureIdentity?, scoped: Bool) throws {
        if scoped {
            guard let identity, identity.pid > 0, identity.token != 0,
                  identity.frame.size.width > 0, identity.frame.size.height > 0 else {
                throw WindowsCaptureGate.unavailable
            }
        }
    }

    public func element(at point: Point) async throws -> ScreenElement? {
        guard point.x.isFinite, point.y.isFinite, abs(point.x) <= 1_000_000_000, abs(point.y) <= 1_000_000_000 else {
            return nil
        }
        try inputHostPolicy.authorize(pointer: true, at: point)
        let x = Int32(point.x), y = Int32(point.y)
        let text = try await WindowsSnapshotReadLane.shared.read {
            Self.string(from: lumiere_uia_element_from_point(x, y))
        }
        // The task-local action window is available here, not on the native worker.
        try inputHostPolicy.validateActionWindow(at: point)
        guard let text, let data = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ElementJSON.self, from: data) else {
            return nil
        }
        return buildElement(decoded, id: ElementID(rawValue: decoded.id), parent: nil, appForPid: { pid in
            processAppRef(pid: Int32(pid))
        })
    }

    public func element(at point: Point, in app: AppRef) async throws -> ScreenElement? {
        guard let hit = try await element(at: point), hit.app?.pid == app.pid else { return nil }
        return hit
    }

    public func pin(_ approved: ScreenElement) async throws -> ScreenElement {
        let id = approved.id.rawValue, lookup = lookupPinnedElement
        // A provider that has not answered is not an absent element. The
        // bounded lane's deadline, occupancy and cancellation propagate, so
        // they cannot be mistaken for a completed negative lookup.
        let text = try await pinReadLane.read { lookup(id) }
        guard let text else {
            throw ApprovedElementError.vanished(approved.id)
        }
        guard let data = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ElementJSON.self, from: data) else {
            throw LumiereError.system(operation: "uia.pin", code: 0)
        }
        let live = buildElement(decoded, id: approved.id, parent: approved.parent, appForPid: { pid in
            processAppRef(pid: Int32(pid))
        })
        if let attribute = ElementIdentity.mismatch(approved: approved, live: live) {
            throw ApprovedElementError.changed(approved.id, attribute: attribute)
        }
        return live
    }

    public func pin(_ approved: ScreenElement, at point: Point) async throws -> ScreenElement {
        let live = try await pin(approved)
        guard let hit = try await element(at: point) else {
            throw ApprovedElementError.covered(approved.id)
        }
        if ElementIdentity.mismatch(approved: live, live: hit) == nil { return live }
        // A hit on a descendant (a label inside the approved button) still
        // lands inside the approved element.
        let isDescendant = try await WindowsSnapshotReadLane.shared.read {
            lumiere_uia_is_descendant_of(live.id.rawValue, hit.id.rawValue) != 0
        }
        try inputHostPolicy.validateActionWindow(at: point)
        if isDescendant { return live }
        throw ApprovedElementError.covered(approved.id)
    }

    private func authorizeMutation(on element: ElementID) throws {
        guard mutationAllowed() else { throw CancellationError() }
        try inputHostPolicy.authorize(pointer: false)
        guard let decoded = Self.decode(lumiere_uia_element_by_runtime_id(element.rawValue)) else {
            throw LumiereError.elementNotFound(element)
        }
        let live = buildElement(decoded, id: element, parent: nil, appForPid: { pid in processAppRef(pid: Int32(pid)) })
        guard !UnverifiedUndoPolicy.isHistoryControl(live) else { throw InputDispatchRefusal.unverifiedUndo }
        if let evidence = ActionWindowContext.current {
            guard let root = evidence.rootElement,
                  lumiere_uia_same_window(root.rawValue, element.rawValue) != 0 else {
                throw InputDispatchRefusal.windowChanged
            }
        }
        // UIA can stall while resolving runtime IDs. Recheck exact foreground/host immediately before mutation.
        try inputHostPolicy.authorize(pointer: false)
    }

    public func perform(_ actionName: String, on element: ElementID) async throws {
        guard !UnverifiedUndoPolicy.isHistoryCommandName(actionName) else { throw InputDispatchRefusal.unverifiedUndo }
        try authorizeMutation(on: element)
        switch try checkedDispatch({ lumiere_uia_perform_checked(element.rawValue, actionName, Self.checkMutation, $0) }) {
        case 0:
            return
        case 3:
            throw AccessibilityActionError.unconfirmed(element, action: actionName)
        default:
            throw AccessibilityActionError.notSent(element, action: actionName)
        }
    }

    public func setValue(_ value: String, on element: ElementID) async throws {
        try authorizeMutation(on: element)
        switch try checkedDispatch({ lumiere_uia_set_value_checked(element.rawValue, value, Self.checkMutation, $0) }) {
        case 0:
            return
        case 3:
            throw AccessibilityActionError.unconfirmed(element, action: "set-value")
        default:
            throw AccessibilityActionError.notSent(element, action: "set-value")
        }
    }

    public func select(_ element: ElementID) async throws {
        try authorizeMutation(on: element)
        switch try checkedDispatch({ lumiere_uia_perform_checked(element.rawValue, "AXSelect", Self.checkMutation, $0) }) {
        case 0: return
        case 3: throw AccessibilityActionError.unconfirmed(element, action: "AXSelect")
        default: throw LumiereError.unsupported("This element cannot be selected")
        }
    }

    public var readsWrittenFields: Bool { true }

    public func readWrittenField(_ element: ScreenElement) async throws -> WrittenFieldReading {
        let id = element.id.rawValue
        let reading: WrittenFieldReading? = try await WindowsSnapshotReadLane.shared.read {
            guard let live = Self.decode(lumiere_uia_element_by_runtime_id(id)) else { return nil }
            return .reading(rawRole: Self.rawRole(of: live), subrole: Self.subrole(of: live), value: live.value,
                            isFocused: live.focused)
        }
        guard let reading else {
            throw ApprovedElementError.vanished(element.id)
        }
        return reading
    }

    func boundedFocusedElement() async throws -> ScreenElement? {
        try await WindowsSnapshotReadLane.shared.read { [self] in focusedElementAtDispatch() }
    }

    public func focusedElementNow(in app: AppRef) async throws -> ScreenElement? {
        guard let focused = try await boundedFocusedElement(), focused.app?.pid == app.pid else { return nil }
        return focused
    }

    public func focusedElementBeside(_ approved: ScreenElement) async throws -> ScreenElement? {
        // Observe focus and resolve the two window identities in the same worker
        // operation. A second queued hop could turn old focus into a new answer.
        try await WindowsSnapshotReadLane.shared.read { [self] in
            guard let focused = focusedElementAtDispatch(), focused.app?.pid == approved.app?.pid,
                  lumiere_uia_same_window(approved.id.rawValue, focused.id.rawValue) != 0 else { return nil }
            return focused
        }
    }

    /// `approved` may be gone, and then nothing tells which window it was in: only the same element or one beside it counts.
    public func pinFocused(inWindowOf approved: ScreenElement) async throws -> ScreenElement? {
        guard let focused = try await focusedElementBeside(approved),
              !WrittenFieldReading.isSecure(rawRole: focused.rawRole, subrole: focused.subrole),
              !WrittenFieldReading.isMasked(focused.value) else { return nil }
        return focused
    }

    public func windowInFront(of app: AppRef, at point: Point?) async -> Rect? {
        guard let window = foregroundWindow(), window.pid == app.pid else { return nil }
        if let point {
            guard point.x.isFinite, point.y.isFinite, abs(point.x) < 1e9, abs(point.y) < 1e9 else { return nil }
            guard (try? inputHostPolicy.authorize(pointer: true, at: point)) != nil else { return nil }
            guard let hit = WindowFromPoint(POINT(x: LONG(point.x), y: LONG(point.y))),
                  let root = GetAncestor(hit, UINT(GA_ROOT)), handleValue(root) == handleValue(window.handle) else { return nil }
        }
        return window.frame
    }

    /// The address and the title of the page a browser shows, for the safety gate. Never part of a snapshot.
    static func page(of app: AppRef) -> (url: URL, title: String)? {
        guard let window = largestVisibleWindow(pid: app.pid),
              let page = decode(lumiere_uia_page_address(uintptr_t(bitPattern: UnsafeRawPointer(window.handle)))),
              let url = page.value.flatMap(URL.init(string:)), url.scheme != nil else { return nil }
        return (url, page.name)
    }

    public func focus(_ element: ElementID) async throws {
        try authorizeMutation(on: element)
        switch try checkedDispatch({ lumiere_uia_set_focus_checked(element.rawValue, Self.checkMutation, $0) }) {
        case 0:
            return
        case 1:
            throw LumiereError.elementNotFound(element)
        default:
            throw AccessibilityActionError.notSent(element, action: "focus")
        }
    }

    /// Live accessibility changes for `app` (or the whole desktop when nil),
    /// driven by the CWinUIA WinEvent watcher. Events from the agent's own
    /// windows are filtered out; scoped to an own-process app the stream
    /// finishes immediately.
    public func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> {
        if let app, isOwnWindow(pid: app.pid) {
            return AsyncStream { $0.finish() }
        }
        return AsyncStream { continuation in
            let box = ChangeEventBox(
                continuation: continuation,
                isOwnWindow: { [weak self] pid in self?.isOwnWindow(pid: pid) ?? true },
                scopedApp: app
            )
            continuation.onTermination = { [weak box] _ in
                box?.terminate()
            }
            box.start(targetPid: app?.pid ?? 0)
        }
    }

    /// Optional observation only. Unknown, busy and cancelled reads yield no
    /// evidence. Input paths must use the throwing variant, never treat nil as authority.
    public func focusedElement() async -> ScreenElement? { try? await boundedFocusedElement() }

    /// Synchronous final focus observation for the classic CLI. Do not retain or log the field value.
    public func focusedElementAtDispatch() -> ScreenElement? {
        guard let decoded = Self.decode(lumiere_uia_focused_element()) else { return nil }
        return buildElement(decoded, id: ElementID(rawValue: decoded.id), parent: nil, appForPid: { pid in
            processAppRef(pid: Int32(pid))
        })
    }

    /// Frames of secure text fields currently on screen, for screenshot
    /// masking. Best-effort: an unavailable UIA tree yields an empty list.
    public func secureFieldRects(in app: AppRef? = nil) async -> [Rect] {
        guard let snapshot = try? await snapshot(AccessibilityQuery(
            app: app, maxElements: 400, maxDepth: 12, interactiveOnly: false, includeOffscreen: false
        )) else { return [] }
        return snapshot.elements.compactMap { element in
            element.subrole == "AXSecureTextField" ? element.frame : nil
        }
    }

    private func appRef(pid: Int32, fallbackName: String) -> AppRef {
        processAppRef(pid: pid, fallbackName: fallbackName)
    }

    private func buildElement(_ element: ElementJSON, id: ElementID, parent: ElementID?, appForPid: (Int) -> AppRef) -> ScreenElement {
        let frame = element.rect.flatMap { rect -> Rect? in
            guard rect.count == 4 else { return nil }
            return Rect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
        }
        // A slider's own number, with its ends; what it shows in words ("1:23") goes apart.
        let range = element.role == "Slider" ? element.range.flatMap { $0.count == 3 ? $0 : nil } : nil
        // The page's address is private and is not text on the screen: it is read apart (`page(of:)`).
        let value = element.password || element.web ? nil
            : range.map { String($0[0]) } ?? element.toggle.map(String.init) ?? element.value
        var built = ScreenElement(
            id: id,
            role: Self.role(of: element),
            rawRole: Self.rawRole(of: element),
            subrole: Self.subrole(of: element),
            title: element.name.isEmpty ? nil : element.name,
            label: nil,
            value: value,
            placeholder: nil,
            help: (element.help?.isEmpty == false) ? element.help : nil,
            frame: frame,
            isEnabled: element.enabled,
            isFocused: element.focused,
            isSelected: element.selected ?? false,
            actions: element.actions ?? (element.focusable ? ["AXFocus"] : []),
            parent: parent,
            depth: element.depth,
            app: appForPid(element.pid)
        )
        if let range {
            (built.minValue, built.maxValue) = (range[1], range[2])
            built.valueDescription = element.value
        }
        return built
    }

    private static func rawRole(of element: ElementJSON) -> String {
        rawRole(controlType: element.role, isPage: element.web, isMultiline: element.multiline, scrolls: element.scrolls)
    }

    /// The macOS name of what a UI Automation control type is.
    static func rawRole(controlType: String, isPage: Bool = false, isMultiline: Bool = false, scrolls: Bool = false) -> String {
        switch controlType {
        case "Document": isPage ? "AXWebArea" : "AXTextArea"
        case "Edit": isMultiline ? "AXTextArea" : "AXTextField"
        case "Group", "Pane", "Custom": scrolls ? "AXScrollArea" : "AXGroup"
        case "Button": "AXButton"
        case "SplitButton": "AXMenuButton"
        case "Hyperlink": "AXLink"
        case "CheckBox": "AXCheckBox"
        case "RadioButton", "TabItem": "AXRadioButton"
        case "Tab": "AXTabGroup"
        case "Menu": "AXMenu"
        case "MenuBar": "AXMenuBar"
        case "MenuItem": "AXMenuItem"
        case "ToolBar": "AXToolbar"
        case "Tree": "AXOutline"
        case "List": "AXList"
        case "DataGrid", "Table": "AXTable"
        case "ListItem", "DataItem", "TreeItem": "AXRow"
        case "Header", "HeaderItem": "AXCell"
        case "Image": "AXImage"
        case "Text": "AXStaticText"
        case "Window": "AXWindow"
        case "ComboBox": "AXComboBox"
        case "Slider": "AXSlider"
        case "Spinner": "AXIncrementor"
        case "ScrollBar": "AXScrollBar"
        case "ProgressBar": "AXProgressIndicator"
        case "ToolTip": "AXHelpTag"
        default: "AXUnknown"
        }
    }

    private static func subrole(of element: ElementJSON) -> String? {
        if element.password { return "AXSecureTextField" }
        if element.role == "TabItem" { return "AXTabButton" }
        if element.dialog { return element.role == "Window" ? "AXDialog" : "AXApplicationDialog" }
        // Only the system draws these: a page can give its own button any identifier.
        guard element.role == "Button", element.framework == "Win32" else { return nil }
        return ["Close": "AXCloseButton", "Minimize": "AXMinimizeButton", "Maximize": "AXZoomButton",
                "Restore": "AXZoomButton"][element.automationID]
    }

    private static func role(of element: ElementJSON) -> ElementRole {
        switch rawRole(of: element) {
        case "AXWebArea": .other
        case "AXTextArea": .textArea
        case "AXScrollArea": .scrollArea
        default: role(forControlTypeName: element.role)
        }
    }

    static func role(forControlTypeName name: String) -> ElementRole {
        switch name {
        case "Button": return .button
        case "Hyperlink": return .link
        case "Edit": return .textField
        case "Document": return .textArea
        case "CheckBox": return .checkbox
        case "RadioButton": return .radio
        case "MenuItem": return .menuItem
        case "Menu": return .menu
        case "MenuBar": return .menuBar
        case "ToolBar": return .toolbar
        case "Tree": return .list
        case "TabItem": return .tab
        // The strip that holds the tabs is not one of them.
        case "Tab": return .group
        case "List", "DataGrid": return .list
        case "ListItem", "DataItem", "HeaderItem", "TreeItem": return .row
        case "Table": return .list
        case "Header": return .cell
        case "Image": return .image
        case "Text": return .staticText
        case "Window": return .window
        case "Group", "Pane": return .group
        case "SplitButton": return .popUpButton
        case "ComboBox": return .comboBox
        case "Slider": return .slider
        default: return .other
        }
    }

    private static func decode(_ json: UnsafeMutablePointer<CChar>?) -> ElementJSON? {
        string(from: json).flatMap { try? JSONDecoder().decode(ElementJSON.self, from: Data($0.utf8)) }
    }

    private static func string(from pointer: UnsafeMutablePointer<CChar>?) -> String? {
        guard let pointer else { return nil }
        defer { lumiere_uia_free(pointer) }
        return String(cString: pointer)
    }
}

/// State handed to the CWinUIA WinEvent hook thread for one
/// `changes(for:)` stream. Owns the stream continuation, resolves change
/// kinds, filters the agent's own windows, and stops the hook exactly once
/// when the stream terminates.
private final class ChangeEventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var terminated = false
    private var handle: UnsafeMutableRawPointer?

    private let continuation: AsyncStream<AccessibilityChange>.Continuation
    private let isOwnWindow: @Sendable (Int32) -> Bool
    private let scopedApp: AppRef?
    /// Only touched on the hook thread.
    private var apps: [Int32: AppRef] = [:]

    init(
        continuation: AsyncStream<AccessibilityChange>.Continuation,
        isOwnWindow: @escaping @Sendable (Int32) -> Bool,
        scopedApp: AppRef?
    ) {
        self.continuation = continuation
        self.isOwnWindow = isOwnWindow
        self.scopedApp = scopedApp
    }

    /// Starts the WinEvent watcher. The native start consumes one retain on
    /// every outcome and releases it only once the hook worker and caller
    /// are done. Termination during startup does not release that retain:
    /// the returned orphan handle is stopped outside the lock.
    func start(targetPid: Int32) {
        guard lock.withLock({ !terminated }) else { return }
        let context = Unmanaged.passRetained(self).toOpaque()
        let started = lumiere_uia_events_start(targetPid, Self.callback, context, Self.releaseContext)
        let orphaned = lock.withLock { () -> UnsafeMutableRawPointer? in
            if terminated { return started }
            self.handle = started
            return nil
        }
        if let orphaned {
            lumiere_uia_events_stop(orphaned)
        }
        // A failed start must not leave the consumer waiting for events.
        if started == nil { continuation.finish() }
    }

    private static let releaseContext: lumiere_uia_event_release_context = { context in
        if let context {
            Unmanaged<ChangeEventBox>.fromOpaque(context).release()
        }
    }

    private static let callback: lumiere_uia_event_callback = { kind, pid, _, context in
        guard let context else { return }
        Unmanaged<ChangeEventBox>.fromOpaque(context).takeUnretainedValue().deliver(kind: Int(kind), pid: Int32(pid))
    }

    private func deliver(kind: Int, pid: Int32) {
        guard lock.withLock({ !terminated }), !isOwnWindow(pid) else { return }
        let changeKind: AccessibilityChange.Kind
        switch kind {
        case 0: changeKind = .treeChanged
        case 1: changeKind = .focusChanged
        case 2: changeKind = .valueChanged
        case 3: changeKind = .windowCreated
        case 4: changeKind = .windowClosed
        case 5: changeKind = .applicationActivated
        default: return
        }
        let app = appRef(forPid: pid)
        guard lock.withLock({ !terminated }) else { return }
        // Never hold the box lock while yielding: onTermination can execute
        // synchronously. A concurrent stream termination discards the yield.
        continuation.yield(AccessibilityChange(kind: changeKind, app: app, at: Date()))
    }

    private func appRef(forPid pid: Int32) -> AppRef? {
        if let scopedApp { return scopedApp }
        if let app = apps[pid] { return app }
        let app = processAppRef(pid: pid)
        apps[pid] = app
        return app
    }

    /// Close delivery and consume the native handle once. The native owner
    /// releases the callback context after worker cleanup, including stop
    /// from a callback, startup races or a bounded wait that times out.
    func terminate() {
        let handle = lock.withLock { () -> UnsafeMutableRawPointer? in
            if terminated { return nil }
            terminated = true
            let current = self.handle
            self.handle = nil
            return current
        }
        if let handle {
            lumiere_uia_events_stop(handle)
        }
    }
}
