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
public final class WindowsAccessibilityReader: WindowBoundVisibleMenuInvoking, WindowBoundMenuExpanding, WindowBoundCheckboxReader, WindowBoundSelectionReader, WindowBoundWholeValueReader, WindowBoundMediaSliderReader, WindowBoundTypedActionAdmitting, @unchecked Sendable {
    private typealias ElementJSON = WindowsSnapshotElementJSON
    private typealias SnapshotJSON = WindowsSnapshotJSON

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let includeConsoleHostsAsOwn: Bool
    private let requireWindowScopedSnapshots: Bool
    public let inputHostPolicy: WindowsInputHostPolicy
    private let mutationAllowed: @Sendable () -> Bool
    /// Same session epoch / availability fence the host supplied for this particular reader.
    /// A metadata-only read needs this fence, not permission to send pixels to a provider.
    public var requiresBoundInstructionWindow: Bool { requireWindowScopedSnapshots }
    var allowsPassiveWindowRead: Bool { requireWindowScopedSnapshots && mutationAllowed() }
    private let pinReadLane: WindowsSnapshotReadLane
    private let lookupPinnedElement: @Sendable (String) -> String?
    private let typedActionLease: (@Sendable () throws -> WindowsInputActionLease)?
    private let typedReaderIdentity = Foundation.UUID()
    /// Snapshot short-ID map (generation-scoped, recorded from every
    /// decoded node before filtering) plus the pinned-element registry.
    /// ElementID-only mutations resolve only through a pin or a raw
    /// runtime ID; a bare short ID refuses, so a snapshot taken
    /// between pin and perform can never retarget a mutation.
    private let identityRegistry = WindowsElementIdentityRegistry()

    private struct TypedScope: Sendable {
        let reader: Foundation.UUID
        let kind: BoundTypedActionKind
        let element: ElementID
        let window: WindowCaptureIdentity
        let root: ElementID
        let lifetime: WindowsTypedActionLifetime
    }
    @TaskLocal private static var typedScope: TypedScope? = nil

    /// Optional outer lease on an entire menu lookup, including re-opening a
    /// menu. Nested typed operations must also satisfy the ORIGINAL physical
    /// revision/deadline. Never acquire fresh authority after user takeover.
    private struct MenuLookupScope: Sendable {
        let reader: Foundation.UUID
        let window: WindowCaptureIdentity
        let root: ElementID
        let fence: @Sendable () -> Bool
        let deadline: ContinuousClock.Instant
    }
    @TaskLocal private static var menuLookup: MenuLookupScope? = nil

    func withMenuLookupAdmission<Result: Sendable>(pid: Int32, until deadline: ContinuousClock.Instant,
        active: @escaping @Sendable () -> Bool,
        operation: @Sendable (@escaping @Sendable () -> Bool) async -> Result) async throws -> Result {
        guard requireWindowScopedSnapshots, Self.menuLookup == nil, Self.typedScope == nil,
              active(), !Task.isCancelled, mutationAllowed(), let typedActionLease,
              let evidence = ActionWindowContext.current, let root = evidence.rootElement,
              evidence.identity.pid == pid, !isOwnWindow(pid: pid), evidence.identity.token != 0,
              ContinuousClock.now < deadline else { throw InputDispatchRefusal.windowChanged }
        let window = evidence.identity
        let lifetime = WindowsTypedActionLifetime(lease: try typedActionLease())
        return try await lifetime.run {
            let original = lifetime.fence()
            let fence: @Sendable () -> Bool = {
                original() && active() && ContinuousClock.now < deadline && WindowsInteractiveDesktop.isCurrent()
                    && isExactForegroundWindow(window) && original() && active() && ContinuousClock.now < deadline
            }
            guard fence() else { throw InputDispatchRefusal.windowChanged }
            let scope = MenuLookupScope(reader: typedReaderIdentity, window: window, root: root, fence: fence, deadline: deadline)
            return await Self.$menuLookup.withValue(scope) { await operation(fence) }
        }
    }

    /// One exact typed transaction in the original session, beginning before its
    /// first state read. No typed state receipt or callback can borrow a newer lease.
    public func withTypedActionAdmission<Result: Sendable>(kind: BoundTypedActionKind, element: ScreenElement,
        within window: WindowCaptureIdentity, operation: @Sendable () async throws -> Result) async throws -> Result {
        guard requireWindowScopedSnapshots, Self.typedScope == nil, mutationAllowed(), !Task.isCancelled,
              let typedActionLease, let evidence = ActionWindowContext.current,
              evidence.identity == window, let root = evidence.rootElement, element.app?.pid == window.pid,
              window.token != 0, !isOwnWindow(pid: window.pid) else { throw InputDispatchRefusal.windowChanged }
        let lifetime = WindowsTypedActionLifetime(lease: try typedActionLease())
        let scope = TypedScope(reader: typedReaderIdentity, kind: kind, element: element.id, window: window,
                               root: root, lifetime: lifetime)
        return try await lifetime.run {
            // Borrow before any further host/window read, not after it.
            try inputHostPolicy.validateActionWindow()
            try lifetime.verify()
            return try await Self.$typedScope.withValue(scope) { try await operation() }
        }
    }

    /// Obtain the original scoped permission before entering any native worker.
    /// A dispatch-queue worker receives the weak closure, not task-local state.
    func typedAdmissionFence(kind: BoundTypedActionKind, element: ElementID,
                             within window: WindowCaptureIdentity) throws -> @Sendable () -> Bool {
        guard let scope = Self.typedScope, scope.reader == typedReaderIdentity,
              scope.kind == kind, scope.element == element, scope.window == window,
              let evidence = ActionWindowContext.current, evidence.identity == scope.window,
              evidence.rootElement == scope.root else { throw InputDispatchRefusal.windowChanged }
        try scope.lifetime.verify()
        let witness = scope.lifetime.fence()
        let outer = Self.menuLookup
        if let outer {
            guard kind == .menuExpansion || kind == .menuInvocation,
                  outer.reader == typedReaderIdentity, outer.window == scope.window,
                  outer.root == scope.root, outer.fence() else { throw InputDispatchRefusal.windowChanged }
        }
        // Metadata workers do not inherit TaskLocal: check only the captured
        // window identity, without title/other-window enumeration, then the
        // original physical revision again before entering COM.
        return { [witness, window] in
            guard witness(), outer?.fence() ?? true, WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window),
                  WindowsInteractiveDesktop.isCurrent() else { return false }
            return witness() && (outer?.fence() ?? true)
        }
    }

    private final class TypedMutationContext {
        let reader: WindowsAccessibilityReader
        let fence: @Sendable () -> Bool
        let window: WindowCaptureIdentity
        let root: ElementID
        init(reader: WindowsAccessibilityReader, fence: @escaping @Sendable () -> Bool,
             window: WindowCaptureIdentity, root: ElementID) {
            self.reader = reader; self.fence = fence; self.window = window; self.root = root
        }
    }

    // Separate checked callback for only the typed receipt ABI. C++ calls it
    // after its last same-handle/state check, synchronously before mutation.
    private static let checkTypedMutation: lumiere_uia_mutation_check = { raw in
        guard let raw else { return 0 }
        let context = Unmanaged<TypedMutationContext>.fromOpaque(raw).takeUnretainedValue()
        guard let evidence = ActionWindowContext.current, evidence.identity == context.window,
              evidence.rootElement == context.root else { return 0 }
        return finalMutationPermitted(stillAllowed: { context.reader.mutationAllowed() && context.fence() }) {
            try WindowsInteractiveDesktop.requireCurrent()
            try context.reader.inputHostPolicy.authorize(pointer: false)
        } ? 1 : 0
    }

    private func checkedTypedDispatch(fence: @escaping @Sendable () -> Bool,
                                      _ body: (UnsafeMutableRawPointer) -> Int32) -> Int32 {
        guard fence(), let scope = Self.typedScope, scope.reader == typedReaderIdentity else { return 4 }
        let context = TypedMutationContext(reader: self, fence: fence, window: scope.window, root: scope.root)
        let result = withExtendedLifetime(context) { body(Unmanaged.passUnretained(context).toOpaque()) }
        // S_OK is not proof of no side effect if the user took over while the
        // actual provider was mutating. Do not retry or credit a typed success.
        if result == 0 && !fence() { return 3 }
        return result
    }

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

    // Only the exact per-session assembly can supply the native watcher lease.
    convenience init(includeConsoleHostsAsOwn: Bool, requireWindowScopedSnapshots: Bool,
                     inputHostPolicy: WindowsInputHostPolicy,
                     mutationAllowed: @escaping @Sendable () -> Bool,
                     typedActionLease: @escaping @Sendable () throws -> WindowsInputActionLease) {
        self.init(includeConsoleHostsAsOwn: includeConsoleHostsAsOwn,
                  requireWindowScopedSnapshots: requireWindowScopedSnapshots,
                  inputHostPolicy: inputHostPolicy, mutationAllowed: mutationAllowed,
                  pinReadLane: .shared, lookupPinnedElement: { id in
                      WindowsAccessibilityReader.string(from: lumiere_uia_element_by_runtime_id(id))
                  }, typedActionLease: typedActionLease)
    }

    // Internal seam for a synthetic runtime-ID provider; production always
    // uses the same process-wide lane and the native UIA bridge.
    init(includeConsoleHostsAsOwn: Bool, requireWindowScopedSnapshots: Bool = false,
         inputHostPolicy: WindowsInputHostPolicy = .requiresHost,
         mutationAllowed: @escaping @Sendable () -> Bool = { true },
         pinReadLane: WindowsSnapshotReadLane,
         lookupPinnedElement: @escaping @Sendable (String) -> String?,
         typedActionLease: (@Sendable () throws -> WindowsInputActionLease)? = nil) {
        self.typedActionLease = typedActionLease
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
                  readAllowed: (@Sendable () -> Bool)?,
                  includePrivacyMaskEvidence: Bool = false, until deadline: ContinuousClock.Instant? = nil) async throws -> AccessibilitySnapshot {
        try Task.checkCancellation()
        guard readAllowed?() ?? true else { throw CancellationError() }
        let windows = readAllowed != nil ? [foregroundWindow(matching: selectedWindow)].compactMap { $0 } : collectWindows()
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
        // The opportunistic sampler can never occupy the primary read lane. At most one
        // extra native mask read may remain blocked process-wide; there is no backlog.
        let lane = WindowsLiveVisionPass.sampling ? WindowsSnapshotReadLane.visualMaskOnly : .shared
        let readBudget: DispatchTimeInterval
        if let deadline {
            guard let remaining = Self.menuBudget(until: deadline) else { throw CancellationError() }
            readBudget = remaining
        } else { readBudget = .seconds(2) } // unchanged default for unrelated snapshots
        let jsonText = try await lane.read(within: readBudget) { () -> String? in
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

        var apps: [Int32: AppRef] = [:]
        func appForPid(_ pid: Int32) -> AppRef {
            if let cached = apps[pid] { return cached }
            let app = processAppRef(pid: pid)
            apps[pid] = app
            return app
        }

        let elements: [ScreenElement]
        if includePrivacyMaskEvidence {
            // Preserve the full coverage path and its existing parent/filter
            // sequencing independently of the ordinary projection.
            let coverageNativeIDs = WindowsSnapshotProjection.unambiguousNativeIDs(decoded.elements)
            var coverageElements = decoded.elements.enumerated().map { index, element in
                var built = buildElement(element, id: WindowsSnapshotProjection.shortID(at: index),
                                         parent: nil, appForPid: appForPid)
                built.nativeID = coverageNativeIDs[index]
                return built
            }
            for (index, element) in decoded.elements.enumerated() {
                if let parent = element.parent, coverageElements.indices.contains(parent) {
                    coverageElements[index].parent = coverageElements[parent].id
                }
            }
            if !query.includeOffscreen {
                coverageElements = zip(coverageElements, decoded.elements).filter { !$1.offscreen }.map(\.0)
            }
            if let roles = query.roles {
                coverageElements = coverageElements.filter { roles.contains($0.role) }
            }
            elements = coverageElements
        } else {
            elements = WindowsSnapshotProjection.ordinary(decoded.elements,
                includeOffscreen: query.includeOffscreen, roles: query.roles) { item, id, parent in
                buildElement(item, id: id, parent: parent, appForPid: appForPid)
            }
        }

        let rootPid = decoded.elements.first?.pid ?? rootWindow?.pid ?? 0
        let app = query.app ?? appForPid(rootPid)
        var snapshot = AccessibilitySnapshot(
            app: app,
            windowTitle: rootWindow?.title,
            elements: elements,
            capturedAt: Date(),
            truncated: decoded.truncated,
            focusedElement: WindowsSnapshotProjection.focusedShortID(decoded.focusedId, in: decoded.elements)
        )
        snapshot.offscreenLeftOut = decoded.offscreenLeftOut
        if includePrivacyMaskEvidence {
            // Preserve the independently rounded mask bounds without substituting
            // them for the more restrictive action geometry on ScreenElement.
            var maskBounds: [ElementID: Rect] = [:]
            var seenMaskIDs = Set<ElementID>()
            for (index, item) in decoded.elements.enumerated() {
                let id = WindowsSnapshotProjection.shortID(at: index)
                let runtimeID = ElementID(rawValue: item.id)
                guard seenMaskIDs.insert(runtimeID).inserted else {
                    // Duplicate runtime ID: no mask for either node.
                    if let first = decoded.elements.firstIndex(where: { $0.id == item.id }) {
                        maskBounds.removeValue(forKey: WindowsSnapshotProjection.shortID(at: first))
                    }
                    continue
                }
                if let rect = item.privacyRect, rect.count == 4 {
                    maskBounds[id] = Rect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
                }
            }
            snapshot.nativePrivacyMaskBounds = maskBounds
        }
        if requireWindowScopedSnapshots, let identity = windowIdentity {
            let current = query.app == nil || readAllowed != nil ? foregroundWindow(matching: selectedWindow) : collectWindows().first {
                handleValue($0.handle) == identity.token
            }
            guard identity.pid == app.pid, rootPid == identity.pid, let current,
                  current.isVisible, !IsIconic(current.handle),
                  identity == WindowCaptureIdentity(pid: current.pid, token: handleValue(current.handle), frame: current.frame) else {
                throw WindowsCaptureGate.unavailable
            }
            snapshot.windowCaptureIdentity = identity
        }
        // Only a snapshot that passed every gate retires the previous
        // generation; record all decoded nodes, before filtering.
        identityRegistry.recordSnapshot(decoded.elements)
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
            processAppRef(pid: pid)
        })
    }

    public func element(at point: Point, in app: AppRef) async throws -> ScreenElement? {
        guard let hit = try await element(at: point), hit.app?.pid == app.pid else { return nil }
        return hit
    }

    public func pin(_ approved: ScreenElement) async throws -> ScreenElement {
        // Identity travels with the approved element: its nativeID, the
        // pin registry, or a raw runtime ID. A short ID with no native
        // identity (empty/duplicate runtime ID) refuses here rather
        // than resolving through whatever snapshot is latest.
        let pinnedEntry = identityRegistry.pinnedEntry(for: approved.id)
        guard let id = pinnedEntry?.runtimeID ?? approved.nativeRawValue else {
            throw ApprovedElementError.vanished(approved.id)
        }
        let lookup = lookupPinnedElement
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
        var live = buildElement(decoded, id: approved.id, parent: approved.parent, appForPid: { pid in
            processAppRef(pid: pid)
        })
        live.nativeID = ElementID(rawValue: id)
        if let attribute = ElementIdentity.mismatch(approved: approved, live: live) {
            throw ApprovedElementError.changed(approved.id, attribute: attribute)
        }
        // The result carries a pinned ID of its own, so perform /
        // setValue / select / focus on it name this element even if a
        // later snapshot reuses the approved short ID for another one.
        if pinnedEntry != nil {
            identityRegistry.refreshPin(approved.id, live: live)
        } else {
            live.id = identityRegistry.registerPin(runtimeID: id, approved: live)
        }
        return live
    }

    // MARK: - Scoped typed media slider, independent of generic pin/perform

    private func checkMediaSliderScope(_ slider: ScreenElement, within window: WindowCaptureIdentity) throws {
        guard mutationAllowed(), !Task.isCancelled else { throw CancellationError() }
        guard let evidence = ActionWindowContext.current, evidence.identity == window,
              evidence.rootElement != nil, slider.role == .slider, slider.app?.pid == window.pid,
              !isOwnWindow(pid: window.pid), slider.frame != nil, window.token != 0 else {
            throw InputDispatchRefusal.windowChanged
        }
        try inputHostPolicy.validateActionWindow()
    }

    /// Windows projects native Name into title and HelpText into help. Keep
    /// only those already-approved identity strings, bounded and exact; no
    /// native string is returned, and an unnamed/unknown slider is not guessed.
    static func mediaIdentityInputs(_ slider: ScreenElement) -> (name: [UInt16], help: [UInt16], compareHelp: Int32)? {
        guard slider.role == .slider, slider.rawRole == "AXSlider", slider.subrole == nil,
              (slider.label ?? "").isEmpty, (slider.placeholder ?? "").isEmpty else { return nil }
        let name = slider.title ?? ""
        let help = slider.help ?? ""
        let named = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let meaningfulHelp = !help.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard named || meaningfulHelp, name.utf8.count <= 16_384, help.utf8.count <= 16_384,
              !name.utf16.contains(0), !help.utf16.contains(0) else { return nil }
        return (Array(name.utf16), Array(help.utf16), help.isEmpty ? 0 : 1)
    }

    private static func withNativeMediaIdentity<Result>(_ fields: (name: [UInt16], help: [UInt16], compareHelp: Int32),
        _ body: (UnsafePointer<lumiere_uia_media_slider_identity>) -> Result) -> Result {
        fields.name.withUnsafeBufferPointer { name in
            fields.help.withUnsafeBufferPointer { help in
                var identity = lumiere_uia_media_slider_identity()
                identity.name = name.baseAddress; identity.name_length = name.count
                identity.compare_help = fields.compareHelp
                identity.help = help.baseAddress; identity.help_length = help.count
                return withUnsafePointer(to: &identity, body)
            }
        }
    }

    private static func mediaSliderIdentity(_ approved: ScreenElement, frame: Rect) -> Bool {
        // The native read itself proved actual runtime ID, retained Slider
        // type, PID/root ancestry, exact Name/Help, and the normal subrole on
        // that same cached handle. Only actual geometry is supplied here; no
        // generic lookup overwrites a decoded ID or caches a different element.
        var location = approved
        location.frame = frame
        return ElementIdentity.mismatch(approved: approved, live: location) == nil
    }

    public func readBoundMediaSlider(_ slider: ScreenElement, within window: WindowCaptureIdentity,
                                     budget: Duration) async throws -> BoundMediaSliderState? {
        try checkMediaSliderScope(slider, within: window)
        let fence = try typedAdmissionFence(kind: .mediaSlider, element: slider.id, within: window)
        guard let fields = Self.mediaIdentityInputs(slider), let sliderRaw = slider.nativeRawValue else { return nil }
        let limited = min(max(budget, .zero), .seconds(1)).components
        let milliseconds = Int(limited.seconds) * 1000 + Int(limited.attoseconds / 1_000_000_000_000_000)
        guard milliseconds > 0 else { return nil }
        let allowed = mutationAllowed
        let reading: BoundMediaSliderState? = try await pinReadLane.read(within: .milliseconds(milliseconds)) { [fence] in
            // A late worker is passive only. No root enumeration, generic
            // element lookup or private value string is permitted here.
            guard fence(), allowed(), WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window) else {
                throw InputDispatchRefusal.windowChanged
            }
            var raw = lumiere_uia_media_slider_reading()
            let status = Self.withNativeMediaIdentity(fields) { identity in
                lumiere_uia_media_slider_read(sliderRaw, UInt(bitPattern: window.token), window.pid, identity, &raw)
            }
            guard fence(), status == 0, raw.handle_generation != 0, allowed(), WindowsInteractiveDesktop.isCurrent(),
                  isExactForegroundWindow(window) else { return nil }
            let frame = Rect(x: Double(raw.left), y: Double(raw.top),
                             width: Double(raw.right) - Double(raw.left), height: Double(raw.bottom) - Double(raw.top))
            guard Self.mediaSliderIdentity(slider, frame: frame) else { return nil }
            return BoundMediaSliderState(sliderID: slider.id, window: window, frame: frame,
                value: raw.value, minimum: raw.minimum, maximum: raw.maximum, smallChange: raw.small_change,
                handleGeneration: raw.handle_generation)
        }
        try checkMediaSliderScope(slider, within: window)
        guard fence() else { throw CancellationError() }
        return reading
    }

    private final class MediaMutationDeadline {
        let reader: WindowsAccessibilityReader
        let deadline: ContinuousClock.Instant
        let fence: @Sendable () -> Bool
        let window: WindowCaptureIdentity
        let root: ElementID
        init(reader: WindowsAccessibilityReader, deadline: ContinuousClock.Instant, fence: @escaping @Sendable () -> Bool,
             window: WindowCaptureIdentity, root: ElementID) {
            self.reader = reader; self.deadline = deadline; self.fence = fence; self.window = window; self.root = root
        }
    }

    private static let checkMediaMutation: @convention(c) (UnsafeMutableRawPointer?) -> Int32 = { raw in
        guard let raw else { return 0 }
        let context = Unmanaged<MediaMutationDeadline>.fromOpaque(raw).takeUnretainedValue()
        guard let evidence = ActionWindowContext.current, evidence.identity == context.window,
              evidence.rootElement == context.root, ContinuousClock.now < context.deadline, context.fence(),
              WindowsAccessibilityReader.checkMutation(Unmanaged.passUnretained(context.reader).toOpaque()) != 0,
              context.fence(), ContinuousClock.now < context.deadline else { return 0 }
        return 1
    }

    private func checkedMediaDispatch(fence: @escaping @Sendable () -> Bool, deadline: ContinuousClock.Instant,
                                      _ body: (UnsafeMutableRawPointer) -> Int32) -> Int32 {
        guard fence(), ContinuousClock.now < deadline, let scope = Self.typedScope,
              scope.reader == typedReaderIdentity, scope.kind == .mediaSlider else { return 4 }
        let admission = MediaMutationDeadline(reader: self, deadline: deadline, fence: fence,
                                              window: scope.window, root: scope.root)
        let result = withExtendedLifetime(admission) { body(Unmanaged.passUnretained(admission).toOpaque()) }
        // A provider which returned success after takeover or budget expiry may
        // already have moved the slider. No next increment or inverse is safe.
        if result == 0 && (!fence() || ContinuousClock.now >= deadline) { return 3 }
        return result
    }

    public func stepBoundMediaSlider(_ slider: ScreenElement, within window: WindowCaptureIdentity,
                                      expected: BoundMediaSliderState, forward: Bool,
                                      target: Double, goal: Double, deadline: ContinuousClock.Instant) async throws {
        try checkMediaSliderScope(slider, within: window)
        let fence = try typedAdmissionFence(kind: .mediaSlider, element: slider.id, within: window)
        guard fence(), ContinuousClock.now < deadline else { throw AccessibilityActionError.notSent(slider.id, action: "media seek") }
        guard expected.sliderID == slider.id, expected.window == window, expected.handleGeneration != 0,
              let fields = Self.mediaIdentityInputs(slider), Self.mediaSliderIdentity(slider, frame: expected.frame),
              let left = Int32(exactly: expected.frame.minX), let top = Int32(exactly: expected.frame.minY),
              let right = Int32(exactly: expected.frame.maxX), let bottom = Int32(exactly: expected.frame.maxY),
              let sliderRaw = slider.nativeRawValue
        else { throw InputDispatchRefusal.windowChanged }
        try inputHostPolicy.authorize(pointer: false)
        // The native checked step independently revalidates the expected
        // value, range, step, retained handle and element geometry, then
        // the original host/session callback before one existing increment.
        var raw = lumiere_uia_media_slider_reading()
        raw.value = expected.value
        raw.minimum = expected.minimum
        raw.maximum = expected.maximum
        raw.small_change = expected.smallChange
        raw.left = left; raw.top = top; raw.right = right; raw.bottom = bottom
        raw.handle_generation = expected.handleGeneration
        let operation = forward ? "AXIncrement" : "AXDecrement"
        let status = checkedMediaDispatch(fence: fence, deadline: deadline) { context in
            Self.withNativeMediaIdentity(fields) { identity in
                withUnsafePointer(to: &raw) { before in
                    lumiere_uia_media_slider_step_checked(sliderRaw, UInt(bitPattern: window.token),
                        window.pid, identity, before, forward ? 1 : 0, target, goal, Self.checkMediaMutation, context)
                }
            }
        }
        switch status {
        case 0: return // complete dispatch only; read the slider independently
        case 4: throw AccessibilityActionError.notSent(slider.id, action: operation)
        case 3: throw AccessibilityActionError.unconfirmed(slider.id, action: operation)
        default: throw AccessibilityActionError.notSent(slider.id, action: operation)
        }
    }

    public func pin(_ approved: ScreenElement, at point: Point) async throws -> ScreenElement {
        let live = try await pin(approved)
        guard let hit = try await element(at: point) else {
            throw ApprovedElementError.covered(approved.id)
        }
        if ElementIdentity.mismatch(approved: live, live: hit) == nil { return live }
        // A hit on a descendant (a label inside the approved button) still
        // lands inside the approved element.
        guard let liveRaw = live.nativeRawValue, let hitRaw = hit.nativeRawValue else {
            throw ApprovedElementError.covered(approved.id)
        }
        let isDescendant = try await WindowsSnapshotReadLane.shared.read {
            lumiere_uia_is_descendant_of(liveRaw, hitRaw) != 0
        }
        try inputHostPolicy.validateActionWindow(at: point)
        if isDescendant { return live }
        throw ApprovedElementError.covered(approved.id)
    }

    /// Reuse the existing final single-element read for typed mutations.
    /// ElementIdentity already excludes mutable state values while preserving
    /// the naming value of an unnamed content role (for example a cell).
    /// Do not erase such a value or treat a receipt as identity evidence.
    static func verifyTypedMutationIdentity(approved: ScreenElement, nativeID: String, live: ScreenElement) throws {
        guard let expected = approved.nativeRawValue, nativeID == expected, live.nativeRawValue == expected else {
            throw InputDispatchRefusal.windowChanged
        }
        guard ElementIdentity.mismatch(approved: approved, live: live) == nil else {
            throw InputDispatchRefusal.windowChanged
        }
    }

    @discardableResult
    private func authorizeMutation(on element: ElementID, matching approved: ScreenElement? = nil,
                                   typedFence: (@Sendable () -> Bool)? = nil) throws -> String {
        // Approved identity travels with the call; a pin resolves to
        // its own approved element for the trait fence below. A bare
        // short ID has neither and refuses, never resolving through
        // the latest snapshot map to a possible new owner.
        let resolved: (runtimeID: String, pinned: WindowsElementIdentityRegistry.PinnedEntry?)?
        if let approved {
            resolved = approved.nativeRawValue.map { ($0, nil) }
        } else {
            resolved = identityRegistry.resolveForMutation(element)
        }
        guard let resolved else { throw LumiereError.elementNotFound(element) }
        let nativeRaw = resolved.runtimeID
        let approved = approved ?? resolved.pinned?.approved
        guard mutationAllowed(), typedFence?() ?? true else { throw CancellationError() }
        try inputHostPolicy.authorize(pointer: false)
        guard typedFence?() ?? true else { throw CancellationError() }
        guard let decoded = Self.decode(lumiere_uia_element_by_runtime_id(nativeRaw)) else {
            throw LumiereError.elementNotFound(element)
        }
        guard typedFence?() ?? true else { throw CancellationError() }
        var live = buildElement(decoded, id: element, parent: nil, appForPid: { pid in processAppRef(pid: pid) })
        live.nativeID = ElementID(rawValue: decoded.id)
        if let approved {
            try Self.verifyTypedMutationIdentity(approved: approved, nativeID: decoded.id, live: live)
        }
        guard typedFence?() ?? true else { throw CancellationError() }
        guard !UnverifiedUndoPolicy.isHistoryControl(live) else { throw InputDispatchRefusal.unverifiedUndo }
        if let evidence = ActionWindowContext.current {
            guard let root = evidence.rootElement,
                  lumiere_uia_same_window(root.rawValue, nativeRaw) != 0 else {
                throw InputDispatchRefusal.windowChanged
            }
        }
        // UIA can stall while resolving runtime IDs. Recheck exact foreground/host immediately before mutation.
        guard typedFence?() ?? true else { throw CancellationError() }
        try inputHostPolicy.authorize(pointer: false)
        guard typedFence?() ?? true else { throw CancellationError() }
        return nativeRaw
    }

    /// Fixed monotonic total wait. New stages never acquire a fresh budget.
    fileprivate static func menuBudget(until deadline: ContinuousClock.Instant) -> DispatchTimeInterval? {
        let duration = min(Duration.seconds(2), ContinuousClock.now.duration(to: deadline))
        guard duration > .zero else { return nil }
        let c = duration.components
        let nanos = c.seconds * 1_000_000_000 + c.attoseconds / 1_000_000_000
        return nanos > 0 ? .nanoseconds(Int(nanos)) : nil
    }

    /// The original execution evidence and revocable fence cross the bounded
    /// queue together; no worker can mint TaskLocal permission or borrow a
    /// newer physical event revision. The host callback uses this exact copy.
    private final class MenuDispatchContext: @unchecked Sendable {
        let host: WindowsInputHostPolicy
        let evidence: ActionWindowEvidence
        let fence: @Sendable () -> Bool
        let ticket = WindowsMenuDispatchTicket()
        init(host: WindowsInputHostPolicy, evidence: ActionWindowEvidence, fence: @escaping @Sendable () -> Bool) {
            self.host = host; self.evidence = evidence; self.fence = fence
        }
    }

    private static let checkMenuHost: lumiere_uia_mutation_check = { raw in
        guard let raw else { return 0 }
        let context = Unmanaged<MenuDispatchContext>.fromOpaque(raw).takeUnretainedValue()
        return ActionWindowContext.$current.withValue(context.evidence) {
            finalMutationPermitted(stillAllowed: { context.ticket.pending && context.fence() }) {
                try WindowsInteractiveDesktop.requireCurrent()
                try context.host.authorize(pointer: false)
            } ? 1 : 0
        }
    }
    private static let commitMenuDispatch: lumiere_uia_mutation_check = { raw in
        guard let raw else { return 0 }
        let context = Unmanaged<MenuDispatchContext>.fromOpaque(raw).takeUnretainedValue()
        // Last callback: no host IPC or hierarchy search between this gate
        // and the sole call into the UIA pattern.
        return context.fence() && context.ticket.enter() ? 1 : 0
    }

    private func dispatchMenu(within window: WindowCaptureIdentity, until deadline: ContinuousClock.Instant,
        fence: @escaping @Sendable () -> Bool,
        _ body: @escaping @Sendable (UnsafeMutableRawPointer) -> Int32) async -> Int32 {
        guard let evidence = ActionWindowContext.current, evidence.identity == window, evidence.rootElement != nil,
              let budget = Self.menuBudget(until: deadline), !Task.isCancelled, fence() else { return 4 }
        let active = mutationAllowed
        let context = MenuDispatchContext(host: inputHostPolicy, evidence: evidence,
            fence: { ContinuousClock.now < deadline && active() && fence() && ContinuousClock.now < deadline })
        do {
            let status = try await pinReadLane.read(within: budget) { [context] in
                guard context.ticket.pending, context.fence() else { return Int32(4) }
                return withExtendedLifetime(context) { body(Unmanaged.passUnretained(context).toOpaque()) }
            }
            let entered = context.ticket.retire()
            if status == 0 { return entered && !Task.isCancelled && context.fence() ? 0 : 3 }
            // A possibly entered action outranks a contradictory provider
            // status. It is not safe to retry even a nominal pre-send refusal.
            return entered ? 3 : status
        } catch {
            // Deadline/Stop wins the claim: any slow provider returning later
            // cannot send if it had not already entered. If it did, do not replay.
            return context.ticket.retire() ? 3 : 4
        }
    }

    /// Strings are inputs only. An unnamed menu, a title alias, dynamic
    /// geometry, or a provider unable to attest an exact role refuses.
    private struct MenuIdentityFields: Sendable {
        let name, help: [UInt16]
        let left, top, right, bottom, kind, subrole: Int32
    }
    private static func menuIdentity(_ e: ScreenElement) -> MenuIdentityFields? {
        let kind: Int32
        switch (e.role, e.rawRole) {
        case (.menuItem, "AXMenuItem"): kind = 0
        case (.menu, "AXMenu"): kind = 1
        default: return nil
        }
        let subrole: Int32
        switch e.subrole {
        case nil: subrole = 0
        case "AXApplicationDialog": subrole = 2
        default: return nil
        }
        let help = e.help ?? ""
        guard e.isEnabled, let app = e.app, !KnownApplications.isPasswordManager(app.bundleID, name: app.name),
              !UnverifiedUndoPolicy.isHistoryControl(e),
              !WrittenFieldReading.isSecure(rawRole: e.rawRole, subrole: e.subrole),
              (e.label ?? "").isEmpty, (e.placeholder ?? "").isEmpty,
              let title = e.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.utf8.count <= 16_384, help.utf8.count <= 16_384, !title.utf16.contains(0), !help.utf16.contains(0),
              let f = e.frame, f.size.width > 0, f.size.height > 0,
              let left = Int32(exactly: f.minX), let top = Int32(exactly: f.minY),
              let right = Int32(exactly: f.maxX), let bottom = Int32(exactly: f.maxY), right > left, bottom > top else { return nil }
        return MenuIdentityFields(name: Array(title.utf16), help: Array(help.utf16),
            left: left, top: top, right: right, bottom: bottom, kind: kind, subrole: subrole)
    }
    private static func withMenuIdentity<R>(_ f: MenuIdentityFields, _ body: (UnsafePointer<lumiere_uia_menu_identity>) -> R) -> R {
        f.name.withUnsafeBufferPointer { n in
            f.help.withUnsafeBufferPointer { h in
                var a = lumiere_uia_menu_identity()
                a.name = n.baseAddress; a.name_length = n.count; a.help = h.baseAddress; a.help_length = h.count
                a.left = f.left; a.top = f.top; a.right = f.right; a.bottom = f.bottom; a.kind = f.kind; a.subrole = f.subrole
                return withUnsafePointer(to: &a, body)
            }
        }
    }

    public func setMenuExpansion(_ expanded: Bool, of element: ScreenElement, within window: WindowCaptureIdentity,
                                 requiring prior: BoundMenuExpansionState?) async -> BoundMenuExpansionOutcome {
        guard element.role == .menuItem, element.actions.contains(expanded ? "AXExpand" : "AXCollapse"),
              let fields = Self.menuIdentity(element), let root = ActionWindowContext.current?.rootElement,
              element.id != root else { return .notSent }
        guard let id = element.nativeRawValue else { return .notSent }
        let rootID = root.rawValue, token = UInt(bitPattern: window.token)
        let deadline = Self.menuLookup?.deadline ?? ContinuousClock.now.advanced(by: .seconds(2))
        do {
            return try await withTypedActionAdmission(kind: .menuExpansion, element: element, within: window) {
                let original = try self.typedAdmissionFence(kind: .menuExpansion, element: element.id, within: window)
                let fence: @Sendable () -> Bool = { ContinuousClock.now < deadline && original() && ContinuousClock.now < deadline }
                return await BoundMenuExpansionTransaction.run(expanded: expanded, requiring: prior, allowed: fence, read: {
                    guard let budget = Self.menuBudget(until: deadline) else { return nil }
                    return try? await self.pinReadLane.read(within: budget) { () -> BoundMenuExpansionState? in
                        guard fence() else { return nil }
                        var raw = lumiere_uia_menu_state()
                        let status = Self.withMenuIdentity(fields) { lumiere_uia_menu_read(id, rootID, token, window.pid, $0, &raw) }
                        guard status == 0, raw.generation != 0, raw.root_generation != 0,
                              raw.expanded == 0 || raw.expanded == 1, fence() else { return nil }
                        return BoundMenuExpansionState(expanded: raw.expanded == 1, generation: raw.generation,
                                                       rootGeneration: raw.root_generation)
                    }
                }, send: { before, desired in
                    guard !Task.isCancelled, fence() else { return .notSent }
                    let status = await self.dispatchMenu(within: window, until: deadline, fence: fence) { context in
                        var raw = lumiere_uia_menu_state()
                        raw.expanded = before.expanded ? 1 : 0; raw.generation = before.generation; raw.root_generation = before.rootGeneration
                        return Self.withMenuIdentity(fields) {
                            lumiere_uia_menu_set_checked(id, rootID, token, window.pid, $0, &raw, desired ? 1 : 0,
                                                       Self.checkMenuHost, Self.commitMenuDispatch, context)
                        }
                    }
                    switch status {
                    case 0: return .accepted
                    case 2, 4: return .notSent
                    default: return .uncertain
                    }
                })
            }
        } catch { return .notSent } // admissions throw only before the transaction begins
    }

    /// Post-gate adapter for one visible fullscreen command. Unlike the
    /// routing/hidden search port, neither root nor parent is discovered
    /// here. Reuse only the approved pair; never open a menu or use keys.
    package func invokeVisibleFullscreenMenu(_ item: ScreenElement,
                                purpose: LocalVisibleMenuPurpose) async -> VisibleWindowMenuInvocation {
        guard !Task.isCancelled, item.actions.contains("AXPress"),
              LocalVisibleMenuPurpose.Subject(item) == purpose.target,
              let original = ActionWindowContext.current, original.identity == purpose.window,
              original.rootElement == purpose.root, original.identity.pid == purpose.target.pid,
              purpose.enterAdapter() else { return .notSent }
        let parent = purpose.topMenu.nativeParent()
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(400))
        do {
            return try await withMenuLookupAdmission(pid: purpose.target.pid, until: deadline, active: mutationAllowed) { fence in
                guard fence(), let binding = await self.boundMenuChild(item, of: parent, within: purpose.window),
                      fence() else { return .notSent }
                switch await self.pressBoundMenuChild(item, of: parent, within: purpose.window, bound: binding) {
                case .done: return .invocationAccepted
                case .refused: return .notSent
                case .unclear: return .possiblySent
                }
            }
        } catch { return .notSent } // admissions fail before the bound callback
    }

    /// Read/recheck membership and generations on the original foreground
    /// menu. No title or replacement lookup. Only callers inside the whole
    /// command lookup admission may ask for this certificate or use it.
    func boundMenuChild(_ item: ScreenElement, of parent: ScreenElement,
                        within window: WindowCaptureIdentity) async -> WindowsMenuChildBinding? {
        guard let outer = Self.menuLookup, outer.reader == typedReaderIdentity, outer.window == window, outer.fence(),
              item.role == .menuItem, item.app?.pid == window.pid, parent.app?.pid == window.pid,
              item.actions.contains("AXPress"), let a = Self.menuIdentity(item), let p = Self.menuIdentity(parent),
              let itemRaw = item.nativeRawValue, let parentRaw = parent.nativeRawValue else { return nil }
        let rootID = outer.root.rawValue, token = UInt(bitPattern: window.token)
        guard let budget = Self.menuBudget(until: outer.deadline) else { return nil }
        return try? await pinReadLane.read(within: budget) { () -> WindowsMenuChildBinding? in
            guard outer.fence() else { return nil }
            var bound = lumiere_uia_menu_child_binding()
            let status = Self.withMenuIdentity(a) { ia in
                Self.withMenuIdentity(p) { pa in
                    lumiere_uia_menu_child_read(itemRaw, ia, parentRaw, pa, rootID, token, window.pid, &bound)
                }
            }
            guard status == 0, outer.fence(), bound.item_generation != 0, bound.parent_generation != 0, bound.root_generation != 0 else { return nil }
            return WindowsMenuChildBinding(item: bound.item_generation, parent: bound.parent_generation, root: bound.root_generation)
        }
    }

    func pressBoundMenuChild(_ item: ScreenElement, of parent: ScreenElement,
                             within window: WindowCaptureIdentity, bound: WindowsMenuChildBinding) async -> WindowsMenuCommand.PressAnswer {
        guard let outer = Self.menuLookup, outer.reader == typedReaderIdentity, outer.window == window, outer.fence(),
              item.role == .menuItem, item.app?.pid == window.pid, parent.app?.pid == window.pid,
              item.actions.contains("AXPress"), let a = Self.menuIdentity(item), let p = Self.menuIdentity(parent),
              let itemRaw = item.nativeRawValue, let parentRaw = parent.nativeRawValue else { return .refused }
        do {
            return try await withTypedActionAdmission(kind: .menuInvocation, element: item, within: window) {
                let fence = try self.typedAdmissionFence(kind: .menuInvocation, element: item.id, within: window)
                let status = await self.dispatchMenu(within: window, until: outer.deadline, fence: fence) { context in
                    var prior = lumiere_uia_menu_child_binding()
                    prior.item_generation = bound.item; prior.parent_generation = bound.parent; prior.root_generation = bound.root
                    return Self.withMenuIdentity(a) { ia in
                        Self.withMenuIdentity(p) { pa in
                            lumiere_uia_menu_child_invoke_checked(itemRaw, ia, parentRaw, pa, outer.root.rawValue,
                                UInt(bitPattern: window.token), window.pid, &prior, Self.checkMenuHost, Self.commitMenuDispatch, context)
                        }
                    }
                }
                switch status {
                case 0: return .done // accepted invoke; does not prove the downstream application effect
                case 2, 4: return .refused
                default: return .unclear
                }
            }
        } catch { return .refused }
    }

    private func checkCheckboxScope(_ element: ScreenElement, within window: WindowCaptureIdentity) throws {
        guard mutationAllowed(), !Task.isCancelled else { throw CancellationError() }
        guard ActionWindowContext.current?.identity == window, element.role == .checkbox,
              element.app?.pid == window.pid, !isOwnWindow(pid: window.pid), window.token != 0 else {
            throw InputDispatchRefusal.windowChanged
        }
        try inputHostPolicy.validateActionWindow()
    }

    public func checkboxState(_ element: ScreenElement, within window: WindowCaptureIdentity) async throws -> BoundCheckboxState? {
        try checkCheckboxScope(element, within: window)
        let fence = try typedAdmissionFence(kind: .checkbox, element: element.id, within: window)
        guard let elementRaw = element.nativeRawValue else { return nil }
        let reading = try await pinReadLane.read { [fence] () -> BoundCheckboxState? in
            guard fence() else { throw CancellationError() }
            var generation: UInt64 = 0
            let raw = lumiere_uia_checkbox_state(elementRaw, UInt(bitPattern: window.token), window.pid, &generation)
            guard fence() else { throw CancellationError() }
            guard generation != 0, raw == 0 || raw == 1 else { return nil }
            return BoundCheckboxState(isOn: raw == 1, handleGeneration: generation)
        }
        try checkCheckboxScope(element, within: window)
        guard fence() else { throw CancellationError() }
        return reading
    }

    public func toggleCheckbox(_ element: ScreenElement, within window: WindowCaptureIdentity,
                               expected: BoundCheckboxState) async throws {
        let fence: @Sendable () -> Bool
        let nativeRaw: String
        do {
            try checkCheckboxScope(element, within: window)
            fence = try typedAdmissionFence(kind: .checkbox, element: element.id, within: window)
            nativeRaw = try authorizeMutation(on: element.id, matching: element, typedFence: fence)
        } catch is CancellationError { throw AccessibilityActionError.notSent(element.id, action: "AXToggle") }
        switch checkedTypedDispatch(fence: fence, { lumiere_uia_checkbox_toggle_checked(nativeRaw, UInt(bitPattern: window.token),
                                                                          window.pid, expected.isOn ? 1 : 0, expected.handleGeneration,
                                                                          Self.checkTypedMutation, $0) }) {
        case 0: return
        case 3: throw AccessibilityActionError.unconfirmed(element.id, action: "AXToggle")
        default: throw AccessibilityActionError.notSent(element.id, action: "AXToggle")
        }
    }

    static func checkboxIdentityInputs(_ element: ScreenElement) -> (name: [UInt16], help: [UInt16], compareHelp: Int32)? {
        guard element.role == .checkbox, element.frame != nil,
              !WrittenFieldReading.isSecure(rawRole: element.rawRole, subrole: element.subrole),
              (element.label ?? "").isEmpty, (element.placeholder ?? "").isEmpty else { return nil }
        let name = element.title ?? ""
        let unnamed = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let help = unnamed ? (element.help ?? "") : ""
        // Binary ToggleState is mutable state, not the name of the control.
        guard !unnamed || !help.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.utf8.count <= 16_384, help.utf8.count <= 16_384,
              !name.utf16.contains(0), !help.utf16.contains(0) else { return nil }
        return (Array(name.utf16), Array(help.utf16), unnamed ? 1 : 0)
    }

    static func checkboxIdentityGeometryMatches(_ approved: ScreenElement, left: Int32, top: Int32,
                                                right: Int32, bottom: Int32, subrole: Int32) -> Bool {
        let width = Int64(right) - Int64(left), height = Int64(bottom) - Int64(top)
        guard width > 0, height > 0, width <= Int64(Int32.max), height <= Int64(Int32.max) else { return false }
        // The native read already proved the exact naming strings, actual ID,
        // PID/type, root, generation and the opposite binary ToggleState.
        var live = approved
        live.role = .checkbox; live.rawRole = "AXCheckBox"
        switch subrole {
        case 0: live.subrole = nil
        case 2: live.subrole = "AXApplicationDialog"
        default: return false
        }
        live.frame = Rect(x: Double(left), y: Double(top), width: Double(width), height: Double(height))
        guard let approvedRaw = approved.nativeRawValue else { return false }
        return (try? verifyTypedMutationIdentity(approved: approved, nativeID: approvedRaw, live: live)) != nil
    }

    public func confirmBoundCheckboxEffect(_ element: ScreenElement, within window: WindowCaptureIdentity,
                                           before: BoundCheckboxState) async throws -> Bool {
        try checkCheckboxScope(element, within: window)
        let fence = try typedAdmissionFence(kind: .checkbox, element: element.id, within: window)
        guard before.handleGeneration != 0, let fields = Self.checkboxIdentityInputs(element) else { return false }
        guard let id = element.nativeRawValue else { return false }
        let reading: (Int32, Int32, Int32, Int32, Int32)? = try await pinReadLane.read { [fence] in
            guard fence(), WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window) else { throw CancellationError() }
            var out = lumiere_uia_checkbox_identity()
            let status = fields.name.withUnsafeBufferPointer { name in
                fields.help.withUnsafeBufferPointer { help in
                    lumiere_uia_checkbox_confirm_toggled(id, UInt(bitPattern: window.token), window.pid,
                        before.isOn ? 1 : 0, before.handleGeneration, name.baseAddress, name.count,
                        fields.compareHelp, help.baseAddress, help.count, &out)
                }
            }
            guard fence(), WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window) else { throw CancellationError() }
            guard status == 0 else { return nil }
            return (out.left, out.top, out.right, out.bottom, out.subrole)
        }
        try checkCheckboxScope(element, within: window)
        guard fence(), let reading else { return false }
        return Self.checkboxIdentityGeometryMatches(element, left: reading.0, top: reading.1, right: reading.2,
                                                    bottom: reading.3, subrole: reading.4)
    }

    private func selectionKind(_ item: ScreenElement, within window: WindowCaptureIdentity) throws -> Int32 {
        guard mutationAllowed(), !Task.isCancelled else { throw CancellationError() }
        guard ActionWindowContext.current?.identity == window, item.app?.pid == window.pid,
              !isOwnWindow(pid: window.pid), window.token != 0 else { throw InputDispatchRefusal.windowChanged }
        try inputHostPolicy.validateActionWindow()
        switch item.role {
        case .row: return 0
        case .tab: return 1
        case .cell: return 2
        case .radio: return 3
        default: throw AccessibilityActionError.notSent(item.id, action: "AXSelect")
        }
    }

    public func selectionState(_ item: ScreenElement, within window: WindowCaptureIdentity) async throws -> BoundSelectionReading {
        let kind = try selectionKind(item, within: window)
        let fence = try typedAdmissionFence(kind: .selection, element: item.id, within: window)
        guard let itemRaw = item.nativeRawValue else { return .unavailable }
        let reading = try await pinReadLane.read { [fence] () -> BoundSelectionReading in
            guard fence() else { throw CancellationError() }
            var generation: UInt64 = 0, type: Int32 = 0
            let raw = lumiere_uia_selection_state(itemRaw, UInt(bitPattern: window.token),
                                                   window.pid, kind, &generation, &type)
            guard fence() else { throw CancellationError() }
            if raw == -2 { return .explicitlyUnsupported }
            guard generation != 0, type > 0, raw == 0 || raw == 1 else { return .unavailable }
            return .known(BoundSelectionState(selected: raw == 1, handleGeneration: generation, nativeType: type))
        }
        _ = try selectionKind(item, within: window)
        guard fence() else { throw CancellationError() }
        return reading
    }

    // Strict counted identity inputs for the selected no-op proof. The normal
    // snapshot may trim a cell value to 500 UTF-8 bytes (cutting at a scalar
    // boundary), so a 497–500 byte observed prefix cannot certify identity.
    static func selectedIdentityInputs(_ item: ScreenElement) -> (name: [UInt16], help: [UInt16], value: [UInt16], compareHelp: Int32, compareValue: Int32)? {
        guard [.row, .cell, .tab, .radio].contains(item.role), item.frame != nil,
              !WrittenFieldReading.isSecure(rawRole: item.rawRole, subrole: item.subrole),
              (item.label ?? "").isEmpty, (item.placeholder ?? "").isEmpty else { return nil }
        let name = item.title ?? ""
        let unnamed = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let help = unnamed ? (item.help ?? "") : ""
        let compareValue = unnamed && item.role == .cell
        let value = compareValue ? (item.value ?? "") : ""
        guard name.utf8.count <= 16_384, help.utf8.count <= 16_384,
              !name.utf16.contains(0), !help.utf16.contains(0), !value.utf16.contains(0) else { return nil }
        if compareValue {
            // A native snapshot prioritizes ToggleState over Value. Do not
            // use that mutable state as an unnamed cell's naming content.
            guard !item.actions.contains("AXToggle"),
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !WrittenFieldReading.isMasked(value), value.utf8.count <= 496 else { return nil }
        } else if unnamed {
            guard !help.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        }
        return (Array(name.utf16), Array(help.utf16), Array(value.utf16), unnamed ? 1 : 0, compareValue ? 1 : 0)
    }

    static func selectedIdentityGeometryMatches(_ approved: ScreenElement, left: Int32, top: Int32,
                                                right: Int32, bottom: Int32, rawRole: Int32, subrole: Int32) -> Bool {
        let width = Int64(right) - Int64(left), height = Int64(bottom) - Int64(top)
        guard width > 0, height > 0, width <= Int64(Int32.max), height <= Int64(Int32.max) else { return false }
        // Native already compared the counted identity strings, actual ID,
        // PID, selection type, root and retained generation. Only actual
        // geometry and role metadata travel back; no new content is returned.
        var live = approved
        switch rawRole {
        case 0: live.rawRole = "AXRow"
        case 1: live.rawRole = "AXCell"
        case 2: live.rawRole = "AXRadioButton"
        default: return false
        }
        switch subrole {
        case 0: live.subrole = nil
        case 1: live.subrole = "AXTabButton"
        case 2: live.subrole = "AXApplicationDialog"
        default: return false
        }
        live.frame = Rect(x: Double(left), y: Double(top), width: Double(width), height: Double(height))
        guard let approvedRaw = approved.nativeRawValue else { return false }
        return (try? verifyTypedMutationIdentity(approved: approved, nativeID: approvedRaw, live: live)) != nil
    }

    public func confirmBoundSelectedItem(_ item: ScreenElement, within window: WindowCaptureIdentity,
                                         expected: BoundSelectionState) async throws -> Bool {
        let kind = try selectionKind(item, within: window)
        let fence = try typedAdmissionFence(kind: .selection, element: item.id, within: window)
        guard expected.selected, expected.handleGeneration != 0, expected.nativeType > 0,
              let fields = Self.selectedIdentityInputs(item) else { return false }
        guard let id = item.nativeRawValue else { return false }
        // The worker borrows only the immutable request and weak lease fence.
        // No TaskLocal admission or strong reader/lease survives a blocked COM read.
        let reading: (Int32, Int32, Int32, Int32, Int32, Int32)? = try await pinReadLane.read { [fence] in
            guard fence(), WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window) else { throw CancellationError() }
            var out = lumiere_uia_selected_identity()
            let status = fields.name.withUnsafeBufferPointer { name in
                fields.help.withUnsafeBufferPointer { help in
                    fields.value.withUnsafeBufferPointer { value in
                        lumiere_uia_selection_confirm_selected(id, UInt(bitPattern: window.token), window.pid, kind,
                            expected.handleGeneration, expected.nativeType, name.baseAddress, name.count,
                            fields.compareHelp, help.baseAddress, help.count, fields.compareValue, value.baseAddress, value.count, &out)
                    }
                }
            }
            guard fence(), WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window) else { throw CancellationError() }
            guard status == 0 else { return nil }
            return (out.left, out.top, out.right, out.bottom, out.raw_role, out.subrole)
        }
        _ = try selectionKind(item, within: window)
        guard fence(), let reading else { return false }
        return Self.selectedIdentityGeometryMatches(item, left: reading.0, top: reading.1, right: reading.2,
                                                    bottom: reading.3, rawRole: reading.4, subrole: reading.5)
    }

    public func selectBoundItem(_ item: ScreenElement, within window: WindowCaptureIdentity, expected: BoundSelectionState) async throws {
        let kind: Int32, fence: @Sendable () -> Bool
        let nativeRaw: String
        do {
            kind = try selectionKind(item, within: window)
            guard !expected.selected, expected.handleGeneration != 0, expected.nativeType > 0 else {
                throw AccessibilityActionError.notSent(item.id, action: "AXSelect")
            }
            fence = try typedAdmissionFence(kind: .selection, element: item.id, within: window)
            nativeRaw = try authorizeMutation(on: item.id, matching: item, typedFence: fence)
        } catch is CancellationError { throw AccessibilityActionError.notSent(item.id, action: "AXSelect") }
        switch checkedTypedDispatch(fence: fence, { lumiere_uia_selection_select_checked(nativeRaw, UInt(bitPattern: window.token), window.pid,
                kind, expected.handleGeneration, expected.nativeType, Self.checkTypedMutation, $0) }) {
        case 0: return
        case 3: throw AccessibilityActionError.unconfirmed(item.id, action: "AXSelect")
        default: throw AccessibilityActionError.notSent(item.id, action: "AXSelect")
        }
    }

    private func wholeValueKind(_ field: ScreenElement, within window: WindowCaptureIdentity) throws -> Int32 {
        guard mutationAllowed(), !Task.isCancelled else { throw CancellationError() }
        guard ActionWindowContext.current?.identity == window, field.app?.pid == window.pid,
              !isOwnWindow(pid: window.pid), window.token != 0 else { throw InputDispatchRefusal.windowChanged }
        guard !WrittenFieldReading.isSecure(rawRole: field.rawRole, subrole: field.subrole),
              !WrittenFieldReading.isMasked(field.value) else { throw TextInsertionError.inputRefused }
        try inputHostPolicy.validateActionWindow()
        switch field.role {
        case .textField: return 0
        case .textArea: return 1
        default: throw TextInsertionError.inputRefused
        }
    }

    public func compareWholeValue(_ expected: String, of field: ScreenElement,
                                  within window: WindowCaptureIdentity) async throws -> BoundWholeValueComparison? {
        let kind = try wholeValueKind(field, within: window)
        guard expected.utf16.count <= 65_536 else { return nil }
        let units = Array(expected.utf16)
        let fence = try typedAdmissionFence(kind: .wholeValue, element: field.id, within: window)
        guard let fieldRaw = field.nativeRawValue else { return nil }
        let comparison = try await pinReadLane.read { [fence] () -> BoundWholeValueComparison? in
            guard fence() else { throw CancellationError() }
            var generation: UInt64 = 0, type: Int32 = 0
            let raw = units.withUnsafeBufferPointer {
                lumiere_uia_whole_value_compare(fieldRaw, UInt(bitPattern: window.token),
                                                 window.pid, kind, $0.baseAddress, $0.count, &generation, &type)
            }
            guard fence() else { throw CancellationError() }
            guard generation != 0, type > 0, raw == 0 || raw == 1 else { return nil }
            return BoundWholeValueComparison(matchesExpected: raw == 1, handleGeneration: generation, nativeType: type)
        }
        _ = try wholeValueKind(field, within: window)
        guard fence() else { throw CancellationError() }
        return comparison
    }

    static func wholeValueIdentityInputs(_ field: ScreenElement) -> (name: [UInt16], help: [UInt16], compareHelp: Int32)? {
        guard [.textField, .textArea].contains(field.role), field.frame != nil,
              !WrittenFieldReading.isSecure(rawRole: field.rawRole, subrole: field.subrole),
              (field.label ?? "").isEmpty, (field.placeholder ?? "").isEmpty else { return nil }
        let name = field.title ?? ""
        let unnamed = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let help = unnamed ? (field.help ?? "") : ""
        // A whole-field value is mutable state, not the name of the field.
        guard !unnamed || !help.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.utf8.count <= 16_384, help.utf8.count <= 16_384,
              !name.utf16.contains(0), !help.utf16.contains(0) else { return nil }
        return (Array(name.utf16), Array(help.utf16), unnamed ? 1 : 0)
    }

    static func wholeValueIdentityGeometryMatches(_ approved: ScreenElement, left: Int32, top: Int32,
                                                  right: Int32, bottom: Int32, rawRole: Int32, subrole: Int32) -> Bool {
        let width = Int64(right) - Int64(left), height = Int64(bottom) - Int64(top)
        guard width > 0, height > 0, width <= Int64(Int32.max), height <= Int64(Int32.max) else { return false }
        var live = approved
        // The native read already proved exact identity strings, actual ID,
        // PID/type, root, retained generation and the complete current value.
        switch rawRole {
        case 0: live.rawRole = "AXTextField"; live.role = .textField
        case 1: live.rawRole = "AXTextArea"; live.role = .textArea
        default: return false
        }
        switch subrole {
        case 0: live.subrole = nil
        case 2: live.subrole = "AXApplicationDialog"
        default: return false
        }
        live.frame = Rect(x: Double(left), y: Double(top), width: Double(width), height: Double(height))
        guard let approvedRaw = approved.nativeRawValue else { return false }
        return (try? verifyTypedMutationIdentity(approved: approved, nativeID: approvedRaw, live: live)) != nil
    }

    public func confirmBoundWholeValueAlreadySatisfied(_ value: String, of field: ScreenElement,
            within window: WindowCaptureIdentity, expected: BoundWholeValueComparison) async throws -> Bool {
        guard let baseline = field.value, baseline.utf16.count <= 65_536, value.utf16.count <= 65_536,
              baseline.utf16.elementsEqual(value.utf16) else { return false }
        return try await confirmBoundWholeValueIdentity(value, of: field, within: window, expected: expected)
    }

    public func confirmBoundWholeValueEffect(_ value: String, of field: ScreenElement,
            within window: WindowCaptureIdentity, expected: BoundWholeValueComparison) async throws -> Bool {
        // A post-dispatch receipt is separate from the already-satisfied
        // branch. Never let an unchanged baseline stand for a new effect.
        guard let baseline = field.value, baseline.utf16.count <= 65_536, value.utf16.count <= 65_536,
              !baseline.utf16.elementsEqual(value.utf16) else { return false }
        return try await confirmBoundWholeValueIdentity(value, of: field, within: window, expected: expected)
    }

    private func confirmBoundWholeValueIdentity(_ value: String, of field: ScreenElement,
            within window: WindowCaptureIdentity, expected: BoundWholeValueComparison) async throws -> Bool {
        let kind = try wholeValueKind(field, within: window)
        let fence = try typedAdmissionFence(kind: .wholeValue, element: field.id, within: window)
        guard expected.matchesExpected, expected.handleGeneration != 0, expected.nativeType > 0,
              value.utf16.count <= 65_536, !ControlCharacterPolicy.containsForbidden(value),
              !WrittenFieldReading.isMasked(value), let fields = Self.wholeValueIdentityInputs(field) else { return false }
        guard let id = field.nativeRawValue else { return false }
        let units = Array(value.utf16)
        let reading: (Int32, Int32, Int32, Int32, Int32, Int32)? = try await pinReadLane.read { [fence] in
            guard fence(), WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window) else { throw CancellationError() }
            var out = lumiere_uia_whole_identity()
            let status = fields.name.withUnsafeBufferPointer { name in
                fields.help.withUnsafeBufferPointer { help in
                    units.withUnsafeBufferPointer { text in
                        lumiere_uia_whole_value_confirm_equal(id, UInt(bitPattern: window.token), window.pid, kind,
                            expected.handleGeneration, expected.nativeType, name.baseAddress, name.count,
                            fields.compareHelp, help.baseAddress, help.count, text.baseAddress, text.count, &out)
                    }
                }
            }
            guard fence(), WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window) else { throw CancellationError() }
            guard status == 0 else { return nil }
            return (out.left, out.top, out.right, out.bottom, out.raw_role, out.subrole)
        }
        _ = try wholeValueKind(field, within: window)
        guard fence(), let reading else { return false }
        return Self.wholeValueIdentityGeometryMatches(field, left: reading.0, top: reading.1, right: reading.2,
                                                      bottom: reading.3, rawRole: reading.4, subrole: reading.5)
    }

    public func replaceBoundWholeValue(_ value: String, before: String, of field: ScreenElement,
                                       within window: WindowCaptureIdentity, expected: BoundWholeValueComparison) async throws {
        let kind: Int32, fence: @Sendable () -> Bool
        do {
            kind = try wholeValueKind(field, within: window)
            fence = try typedAdmissionFence(kind: .wholeValue, element: field.id, within: window)
        } catch is CancellationError { throw TextInsertionError.inputRefused }
        guard expected.matchesExpected, expected.handleGeneration != 0, expected.nativeType > 0,
              value.utf16.count <= 65_536, before.utf16.count <= 65_536,
              !ControlCharacterPolicy.containsForbidden(value) else { throw TextInsertionError.inputRefused }
        let oldUnits = Array(before.utf16), newUnits = Array(value.utf16)
        let nativeRaw: String
        do { nativeRaw = try authorizeMutation(on: field.id, matching: field, typedFence: fence) }
        catch let refusal as InputDispatchRefusal { throw refusal }
        catch { throw TextInsertionError.inputRefused }
        let result = checkedTypedDispatch(fence: fence) { context in
            oldUnits.withUnsafeBufferPointer { old in
                newUnits.withUnsafeBufferPointer { new in
                    lumiere_uia_whole_value_set_checked(nativeRaw, UInt(bitPattern: window.token), window.pid, kind,
                        old.baseAddress, old.count, new.baseAddress, new.count, expected.handleGeneration,
                        expected.nativeType, Self.checkTypedMutation, context)
                }
            }
        }
        switch result {
        case 0: return
        case 3: throw TextInsertionError.effectUnconfirmed
        default: throw TextInsertionError.inputRefused
        }
    }

    public func perform(_ actionName: String, on element: ElementID) async throws {
        // An ID and action name alone cannot bind an expansion receipt.
        if ["expand", "collapse", "axexpand", "axcollapse", "expandcollapse"].contains(actionName.lowercased()) {
            throw AccessibilityActionError.notSent(element, action: actionName)
        }
        guard !UnverifiedUndoPolicy.isHistoryCommandName(actionName) else { throw InputDispatchRefusal.unverifiedUndo }
        let nativeRaw = try authorizeMutation(on: element)
        switch try checkedDispatch({ lumiere_uia_perform_checked(nativeRaw, actionName, Self.checkMutation, $0) }) {
        case 0:
            return
        case 3:
            throw AccessibilityActionError.unconfirmed(element, action: actionName)
        default:
            throw AccessibilityActionError.notSent(element, action: actionName)
        }
    }

    public func setValue(_ value: String, on element: ElementID) async throws {
        let nativeRaw = try authorizeMutation(on: element)
        switch try checkedDispatch({ lumiere_uia_set_value_checked(nativeRaw, value, Self.checkMutation, $0) }) {
        case 0:
            return
        case 3:
            throw AccessibilityActionError.unconfirmed(element, action: "set-value")
        default:
            throw AccessibilityActionError.notSent(element, action: "set-value")
        }
    }

    public func select(_ element: ElementID) async throws {
        let nativeRaw = try authorizeMutation(on: element)
        let status = try checkedDispatch { lumiere_uia_perform_checked(nativeRaw, "AXSelect", Self.checkMutation, $0) }
        try Self.checkSelectionResult(status, on: element)
    }

    /// The native probe could not find this ID (1), or could not establish the pattern (2).
    /// Neither is evidence that a different input route should be attempted.
    static func checkSelectionResult(_ status: Int32, on element: ElementID) throws {
        switch status {
        case 0: return
        case 1, 2: throw AccessibilityActionError.notSent(element, action: "AXSelect")
        case 4: throw CancellationError()
        case LUMIERE_UIA_SELECTION_PATTERN_ABSENT: throw LumiereError.unsupported("This element cannot be selected")
        default: throw AccessibilityActionError.unconfirmed(element, action: "AXSelect")
        }
    }

    public var readsWrittenFields: Bool { true }

    public func readWrittenField(_ element: ScreenElement) async throws -> WrittenFieldReading {
        guard let id = element.nativeRawValue else { throw ApprovedElementError.vanished(element.id) }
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
                  let approvedRaw = approved.nativeRawValue, let focusedRaw = focused.nativeRawValue,
                  lumiere_uia_same_window(approvedRaw, focusedRaw) != 0 else { return nil }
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
        let nativeRaw = try authorizeMutation(on: element)
        switch try checkedDispatch({ lumiere_uia_set_focus_checked(nativeRaw, Self.checkMutation, $0) }) {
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
            processAppRef(pid: pid)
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

    private func buildElement(_ element: ElementJSON, id: ElementID, parent: ElementID?, appForPid: (Int32) -> AppRef) -> ScreenElement {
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
