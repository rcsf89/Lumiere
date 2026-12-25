// A desktop invocation is admitted before its async task runs. Carry that
// exact admission epoch into the assembly, not a fresh one sampled after a
// lock/resume. This is a stale-work fence, not a source of permission.
public struct WindowsExplicitActivationTicket: Sendable {
    private let epoch: UInt64
    private let validate: @Sendable (UInt64) -> Bool

    public init(epoch: UInt64, validate: @escaping @Sendable (UInt64) -> Bool) {
        self.epoch = epoch
        self.validate = validate
    }

    // The validator may take the desktop mirror lock. Never call it while
    // holding the assembly's session lock (the mirror fences the assembly).
    public var isCurrent: Bool { validate(epoch) }
}
