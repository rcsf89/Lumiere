import Foundation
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
    static var unavailable: LumiereError { .invalidInput("Não há cobertura de privacidade verificável para esta captura.") }

    func open(_ value: UInt64) { lock.withLock { generation = value } }
    func invalidate() { lock.withLock { generation = nil } }

    /// Fence capture synchronously (Windows session unavailable): no ticket
    /// is issued or honoured while suspended, and the epoch bump retires
    /// every ticket issued so far for good, across any later resume/reopen.
    func suspend() {
        lock.withLock {
            suspended = true
            epoch &+= 1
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

    /// Empty is valid only after a **successful, complete** non-empty UIA response.
    /// No usable bounds for a recognised secure field means **no image**.
    static func masks(for snapshot: AccessibilitySnapshot, covering obs: WindowsWindowObservation) throws -> Set<Rect> {
        // The native walker returns at its depth limit without visiting any children.
        guard !snapshot.truncated, snapshot.offscreenLeftOut != true, !snapshot.elements.isEmpty,
              !snapshot.elements.contains(where: { $0.depth >= 12 }), snapshot.app.pid == obs.pid else { throw unavailable }
        var masks = Set<Rect>()
        for element in snapshot.elements where SurfaceClassifier.isSecureTextField(element) || element.subrole == "AXSecureTextField" {
            guard let box = element.frame, box.minX.isFinite, box.minY.isFinite, box.maxX.isFinite, box.maxY.isFinite,
                  box.size.width > 0, box.size.height > 0, let clipped = box.intersection(obs.frame),
                  clipped.size.width > 0, clipped.size.height > 0 else { throw unavailable }
            masks.insert(clipped)
        }
        return masks
    }

    static func requireMatchingMasks(_ before: Set<Rect>, _ after: Set<Rect>) throws {
        guard before == after else { throw unavailable }
    }

    /// Pure sequencing seam: a late read or render from another session is never published.
    func verifiedFrame<Output: Sendable>(_ version: UInt64,
        readMasks: () async throws -> Set<Rect>, render: (Set<Rect>) throws -> Output,
        verifyScope: () throws -> Void) async throws -> Output {
        try check(version); try verifyScope()
        let before = try await readMasks()
        try check(version); try verifyScope()
        let frame = try render(before)
        try check(version); try verifyScope()
        let after = try await readMasks()
        try check(version); try verifyScope()
        try Self.requireMatchingMasks(before, after)
        return frame
    }

    static func target(excluding own: Set<Int32>) throws -> (AppRef, WindowsWindowObservation) {
        guard let win = foregroundWindow(), win.isVisible, !own.contains(win.pid),
              win.frame.size.width > 0, win.frame.size.height > 0 else { throw unavailable }
        let app = win.appRef
        guard !KnownApplications.isPasswordManager(app.bundleID, name: app.name) else { throw unavailable }
        return (app, WindowsWindowObservation(pid: win.pid, token: handleValue(win.handle), frame: win.frame))
    }

    /// Last check on the actual captured HWND, not a foreground lookup attributed to an earlier image.
    func maySend(_ capture: VerifiedWindowCapture, reader: WindowsAccessibilityReader) -> Bool {
        do {
            try check(capture.generation)
            let (_, current) = try Self.target(excluding: reader.ownProcessIDs)
            guard current.captureIdentity == capture.window else { return false }
            try WindowsScreenSource().validateWindow(current)
            guard try Self.target(excluding: reader.ownProcessIDs).1.captureIdentity == capture.window else { return false }
            try check(capture.generation)
            return true
        } catch { return false }
    }

    func capture(_ config: CaptureConfiguration, reader: WindowsAccessibilityReader) async throws -> ScreenFrame {
        let version = try ticket()
        try check(version)
        let (app, obs) = try Self.target(excluding: reader.ownProcessIDs)
        // Do not share pinned-window state across separate frame requests.
        let source = WindowsScreenSource()
        func checkScope() throws {
            try check(version)
            try obs.requireSame(as: Self.target(excluding: reader.ownProcessIDs).1)
            try source.validateWindow(obs)
            if let requested = config.display {
                let mon = try WindowsScopeSelection.monitor(requested, in: collectDisplays())
                let footprint = Rect(x: Double(mon.left), y: Double(mon.top), width: Double(mon.width), height: Double(mon.height))
                guard footprint.intersection(obs.frame) == obs.frame else { throw Self.unavailable }
            }
        }
        func verifiedMasks() async throws -> Set<Rect> {
            let tree = try await reader.snapshot(AccessibilityQuery(app: app, maxElements: 400, maxDepth: 12,
                interactiveOnly: false, includeOffscreen: true), selectedWindow: obs.token)
            guard tree.windowCaptureIdentity == obs.captureIdentity else { throw Self.unavailable }
            return try Self.masks(for: tree, covering: obs)
        }
        var frame = try await verifiedFrame(version, readMasks: verifiedMasks, render: { before in
            // PrintWindow only, never raw monitor pixels on failure.
            try source.captureWindow(pid: app.pid, maxDimension: config.maxDimension, format: config.format,
                                     maskRects: Array(before), observation: obs)
        }, verifyScope: checkScope)
        guard frame.frameInPoints == obs.frame else { throw Self.unavailable }
        frame.verifiedWindowCapture = VerifiedWindowCapture(window: obs.captureIdentity, generation: version)
        return frame
    }
}
