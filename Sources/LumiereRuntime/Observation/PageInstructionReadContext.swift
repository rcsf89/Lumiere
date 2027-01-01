import LumiereCore

/// Text already present on an observation, plus optional nonpersistent platform/page identity.
/// Not serialized; no pixel access, additional address, field, or title read is needed to form it.
struct PageInstructionReadContext: Equatable, Sendable {
    let document: ScreenDocument
    let window: WindowCaptureIdentity?
    let fingerprint: UInt64?

    init(_ snapshot: AccessibilitySnapshot) {
        document = ScreenDocument(snapshot: snapshot)
        window = snapshot.windowCaptureIdentity
        fingerprint = snapshot.pageFingerprint
    }

    enum Match: Equatable, Sendable { case fullEligible, partialOnly, different }

    func match(_ read: AccessibilitySnapshot) -> Match {
        guard document.applicationPID == read.app.pid else { return .different }
        if let window {
            // A native identity must never be downgraded to an app-only or title-only read.
            guard window.pid == document.applicationPID, window.token != 0, read.windowCaptureIdentity == window else { return .different }
        }
        var missing = false
        if let wanted = document.applicationBundleID {
            if let actual = read.app.bundleID { if actual != wanted { return .different } }
            else { missing = true }
        }
        if let wanted = document.windowTitle {
            if let actual = read.windowTitle { if actual != wanted { return .different } }
            else { missing = true }
        }
        if let wanted = fingerprint {
            if let actual = read.pageFingerprint { if actual != wanted { return .different } }
            else { missing = true }
        }
        // A Mac sweep can learn its AXWebArea fingerprint only during a later part. Keep real
        // protective signals and the progress of a compatible partial read, but this part cannot
        // clear the full-reading requirement until previously known evidence has been corroborated.
        return missing ? .partialOnly : .fullEligible
    }
}
