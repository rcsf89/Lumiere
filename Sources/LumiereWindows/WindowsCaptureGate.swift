import Foundation
import WinSDK
import LumiereCore
import LumierePlatform
import LumiereRuntime

/// GUI images are limited to the exact foreground window whose accessibility
/// data we can verify. The rest of the desktop is not covered by that UIA tree.
final class WindowsCaptureGate: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64?
    /// Suspension epoch: every `suspend()` bumps it, so tickets issued
    /// before a suspend stay invalid after `resume()`, when only fresh
    /// tickets check out.
    private var epoch: UInt64 = 0
    private var suspended = false
    // A worker carries an additional non-reusable issuance (not just the
    // numeric generation sent in VerifiedWindowCapture). Even a coincidental
    // reuse of the numeric ticket cannot revive a retired in-flight render.
    fileprivate final class RenderRevision: Sendable {}
    struct RenderAdmission: Sendable {
        let version: UInt64
        fileprivate let revision: RenderRevision
    }
    private var renderRevision = RenderRevision()
    static var unavailable: LumiereError { .invalidInput("Não há cobertura de privacidade verificável para esta captura.") }

    func open(_ value: UInt64) {
        lock.withLock { generation = value; renderRevision = RenderRevision() }
    }
    func invalidate() {
        lock.withLock { generation = nil; renderRevision = RenderRevision() }
    }

    /// Fence capture synchronously (Windows session unavailable): no ticket
    /// is issued or honoured while suspended, and the epoch bump retires
    /// every ticket issued so far for good, across any later resume/reopen.
    func suspend() {
        lock.withLock {
            suspended = true
            epoch &+= 1
            renderRevision = RenderRevision()
        }
    }

    /// Capture may be ticketed again, but only under the new epoch: a
    /// pre-suspend ticket never becomes valid again. Resuming does not
    /// reopen a generation that was invalidated while suspended, and
    /// opening a generation while suspended issues nothing until resume.
    func resume() { lock.withLock { suspended = false } }

    /// Epoch 0 keeps the historical ticket == generation; later epochs mix
    /// the epoch in so old and new tickets for one generation differ.
    private func currentTicketLocked() -> UInt64? {
        guard !suspended, let generation else { return nil }
        return generation ^ (epoch &* 0x9E37_79B9_7F4A_7C15)
    }

    func ticket() throws -> UInt64 {
        guard let value = lock.withLock({ currentTicketLocked() }) else { throw Self.unavailable }
        return value
    }
    func check(_ value: UInt64) throws {
        try Task.checkCancellation()
        guard lock.withLock({ currentTicketLocked() == value }) else { throw Self.unavailable }
    }

    func renderAdmission() throws -> RenderAdmission {
        guard let value = lock.withLock({ currentTicketLocked().map {
            RenderAdmission(version: $0, revision: renderRevision)
        } }) else { throw Self.unavailable }
        return value
    }
    func check(_ admission: RenderAdmission) throws {
        try Task.checkCancellation()
        guard lock.withLock({ currentTicketLocked() == admission.version && renderRevision === admission.revision })
        else { throw Self.unavailable }
    }

    /// Empty is valid only after a **successful, complete** non-empty UIA response.
    /// No usable bounds for a recognised secure field means **no image**.
    static func masks(for snapshot: AccessibilitySnapshot, covering obs: WindowsWindowObservation,
                      ownProcessIDs: Set<Int32> = []) throws -> Set<Rect> {
        // The native walker returns at its depth limit without visiting any children.
        guard !snapshot.truncated, snapshot.offscreenLeftOut != true, !snapshot.elements.isEmpty,
              !snapshot.elements.contains(where: { $0.depth >= 12 }), snapshot.app.pid == obs.pid,
              Set(snapshot.elements.map(\.id)).count == snapshot.elements.count,
              !snapshot.elements.contains(where: { element in
                  element.app.map { ownProcessIDs.contains($0.pid) || SurfaceClassifier.isPasswordManagerSurface(app: $0) } ?? false
              }),
              let footprint = WindowsPixelFootprint(frame: obs.frame) else { throw unavailable }
        var masks = Set<Rect>()
        for element in snapshot.elements where SurfaceClassifier.isSecureTextField(element) || element.subrole == "AXSecureTextField" {
            // Never infer secure mask geometry from the action's narrowed RECT.
            guard let box = snapshot.nativePrivacyMaskBounds?[element.id],
                  let clipped = try? WindowsPixelPrivacy.verifiedClippedRect(box, footprint: footprint)
            else { throw unavailable }
            masks.insert(clipped)
        }
        return masks
    }

    static func requireMatchingMasks(_ before: Set<Rect>, _ after: Set<Rect>) throws {
        guard before == after else { throw unavailable }
    }

    /// Pure sequencing seam: a late read or render from another session is never published.
    func verifiedFrame<Output: Sendable>(_ version: UInt64,
        readMasks: () async throws -> Set<Rect>, render: (Set<Rect>) async throws -> Output,
        verifyScope: () throws -> Void) async throws -> Output {
        try check(version); try verifyScope()
        let before = try await readMasks()
        try check(version); try verifyScope()
        let frame = try await render(before)
        try check(version); try verifyScope()
        let after = try await readMasks()
        try check(version); try verifyScope()
        try Self.requireMatchingMasks(before, after)
        return frame
    }

    private static func currentDpiMode() -> WindowsCaptureDpiPolicy.Mode? {
        WindowsCaptureDpiPolicy.mode(GetThreadDpiAwarenessContext(), isPerMonitor: {
            AreDpiAwarenessContextsEqual($0, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE)
        }, isPerMonitorV2: {
            AreDpiAwarenessContextsEqual($0, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
        })
    }

    static func target(excluding own: Set<Int32>, matching token: Int? = nil) throws -> (AppRef, WindowsWindowObservation) {
        // UIA bounds are physical screen pixels; GetWindowRect may instead
        // return virtualized coordinates to an unaware/system-aware caller.
        // The process-default setter can legally fail or be superseded by a
        // different thread context. Refuse rather than changing the context.
        guard currentDpiMode() != nil else { throw unavailable }
        guard let win = foregroundWindow(matching: token), win.isVisible, !own.contains(win.pid),
              win.frame.size.width > 0, win.frame.size.height > 0 else { throw unavailable }
        let app = win.appRef
        guard !KnownApplications.isPasswordManager(app.bundleID, name: app.name) else { throw unavailable }
        return (app, WindowsWindowObservation(pid: win.pid, token: handleValue(win.handle), frame: win.frame))
    }

    /// Last check on the actual captured HWND, not a foreground lookup attributed to an earlier image.
    func maySend(_ capture: VerifiedWindowCapture, reader: WindowsAccessibilityReader) -> Bool {
        do {
            try check(capture.generation)
            let (_, current) = try Self.target(excluding: reader.ownProcessIDs, matching: capture.window.token)
            guard current.captureIdentity == capture.window else { return false }
            try WindowsScreenSource().validateWindow(current)
            guard try Self.target(excluding: reader.ownProcessIDs, matching: capture.window.token).1.captureIdentity == capture.window else { return false }
            try check(capture.generation)
            return true
        } catch { return false }
    }

    func capture(_ config: CaptureConfiguration, reader: WindowsAccessibilityReader,
                 renderLane: WindowsSnapshotReadLane = WindowsScopedRenderLane.shared) async throws -> ScreenFrame {
        // Capture the original admission and optional watch identity in the
        // caller. A dispatched render never asks a fresh TaskLocal for rights.
        let admission = try renderAdmission()
        let version = admission.version
        let live = WindowsLiveVisionPass.current
        try check(admission)
        if let live { guard live.proof.generation == version, live.isCurrent else { throw Self.unavailable } }
        try WindowsInteractiveDesktop.requireCurrent()
        guard let dpi = Self.currentDpiMode() else { throw Self.unavailable }
        let ownProcessIDs = reader.ownProcessIDs
        let (app, obs) = try Self.target(excluding: ownProcessIDs)
        let proof = VerifiedWindowCapture(window: obs.captureIdentity, generation: version,
            visualRequest: live?.proof.visualRequest)
        // Retired native calls must not retain an entire visual-pass/session
        // graph through its closures. A missing original pass denies a watch.
        let watchAllowed: (@Sendable () -> Bool)? = live.map { pass in
            { @Sendable [weak pass] in pass?.accepts(proof) == true }
        }
        let checkLifetime: @Sendable () throws -> Void = { [self] in
            try check(admission)
            guard watchAllowed?() ?? true else { throw Self.unavailable }
            try check(admission)
        }
        // Do not share pinned-window state across separate frame requests.
        // No HWND/GDI/WIC object is created here or carried across an await.
        let source = WindowsScreenSource()
        let checkScope: @Sendable (() throws -> Void) throws -> Void = { fence in
            try fence()
            try WindowsInteractiveDesktop.requireCurrent()
            guard Self.currentDpiMode() == dpi else { throw Self.unavailable }
            // Refuse a replacement HWND before even querying its metadata.
            try fence()
            try obs.requireSame(as: Self.target(excluding: ownProcessIDs, matching: obs.token).1)
            try fence()
            try source.validateWindow(obs)
            try fence()
            if let requested = config.display {
                let mon = try WindowsScopeSelection.monitor(requested, in: collectDisplays())
                let footprint = Rect(x: Double(mon.left), y: Double(mon.top), width: Double(mon.width), height: Double(mon.height))
                guard footprint.intersection(obs.frame) == obs.frame else { throw Self.unavailable }
            }
            // Metadata can block, and thread DPI/desktop may have changed.
            // The original exact window and immutable admission still apply.
            try fence()
            try WindowsInteractiveDesktop.requireCurrent()
            guard Self.currentDpiMode() == dpi else { throw Self.unavailable }
            try fence()
            try obs.requireSame(as: Self.target(excluding: ownProcessIDs, matching: obs.token).1)
            try fence()
        }
        func verifiedMasks() async throws -> Set<Rect> {
            let tree = try await reader.snapshot(AccessibilityQuery(app: app, maxElements: 400, maxDepth: 12,
                interactiveOnly: false, includeOffscreen: true), selectedWindow: obs.token, readAllowed: watchAllowed,
                includePrivacyMaskEvidence: true)
            guard tree.windowCaptureIdentity == obs.captureIdentity else { throw Self.unavailable }
            return try Self.masks(for: tree, covering: obs, ownProcessIDs: ownProcessIDs)
        }
        var frame = try await verifiedFrame(version, readMasks: verifiedMasks, render: { before in
            try await WindowsScopedRenderLane.render(lane: renderLane, original: checkLifetime, scope: checkScope) { checks in
                // One synchronous worker owns the entire protected native
                // render, including its eventual same-thread cleanup. A stuck
                // call cannot send or read subsequent pixels after retirement.
                try source.captureWindow(pid: app.pid, maxDimension: config.maxDimension, format: config.format,
                    maskRects: Array(before), observation: obs, verifyPermit: checks.verifyScope,
                    verifyLifetime: checks.verifyLifetime)
            }
        }, verifyScope: { try checkScope(checkLifetime) })
        guard frame.frameInPoints == obs.frame else { throw Self.unavailable }
        try checkLifetime()
        frame.verifiedWindowCapture = proof
        return frame
    }
}
