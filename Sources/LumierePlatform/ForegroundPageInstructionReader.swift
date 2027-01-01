import LumiereCore

/// Result of a full text-only accessibility read addressed to the original native foreground window.
/// `unavailable` is a current target the platform could not read; `superseded` supplies no evidence.
public enum ForegroundPageInstructionSnapshot: Sendable {
    case read(AccessibilitySnapshot)
    case unavailable
    case superseded
}

/// Opt-in; ordinary readers and passive short probes retain their existing APIs. The original full
/// query (including offscreen inclusion, bounds, and multi-part sweep identity) must not be narrowed
/// or silently replaced by an unbound whole-app or short-controls read.
public protocol ForegroundPageInstructionReader: Sendable {
    /// A protected reader requires its original native identity even when a caller presents a
    /// snapshot without it. This is a fixed capability, not a momentary permission check.
    var requiresBoundInstructionWindow: Bool { get }
    /// Checks the original foreground identity without enumerating other windows. A known title
    /// is compared only on that same token, never requested from a replacement window.
    func instructionWindowIsCurrent(_ window: WindowCaptureIdentity, matchingTitle: String?) -> Bool
    func fullInstructionSnapshot(_ query: AccessibilityQuery, in window: WindowCaptureIdentity,
                                 whileAllowed: @escaping @Sendable () -> Bool) async -> ForegroundPageInstructionSnapshot
}
