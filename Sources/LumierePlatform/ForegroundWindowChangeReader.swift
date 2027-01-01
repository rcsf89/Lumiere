import LumiereCore

/// Optional, read-only capability. A protected observer must not use a generic application or
/// desktop tree as a substitute. Query only the already-authorised foreground native window;
/// check permission and identity at native admission and again before returning the result.
public protocol ForegroundWindowChangeReader: Sendable {
    func passiveChangeSnapshot(in window: WindowCaptureIdentity,
                               whileAllowed: @escaping @Sendable () -> Bool) async throws -> AccessibilitySnapshot
}
