import LumiereCore
import LumierePlatform

extension WindowsAccessibilityReader: ForegroundWindowChangeReader {
    /// A compact, read-only probe on the PRIMARY lane, pinned to the original native target.
    /// The graph is never taken from an unbound app fallback; no pixel or input API is used.
    public func passiveChangeSnapshot(in window: WindowCaptureIdentity,
                                      whileAllowed: @escaping @Sendable () -> Bool) async throws -> AccessibilitySnapshot {
        let allowed: @Sendable () -> Bool = {
            whileAllowed() && self.allowsPassiveWindowRead && WindowsInteractiveDesktop.isCurrent() && isExactForegroundWindow(window)
        }
        guard allowed() else { throw WindowsCaptureGate.unavailable }
        let query = AccessibilityQuery(shortCheckOf: AppRef(name: "", pid: window.pid))
        let tree = try await snapshot(query, selectedWindow: window.token, readAllowed: allowed)
        guard allowed(), tree.app.pid == window.pid, tree.windowCaptureIdentity == window else { throw WindowsCaptureGate.unavailable }
        return tree
    }
}
