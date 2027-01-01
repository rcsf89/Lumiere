/// Receipt policy for a native API that reports the number of input stream
/// events accepted, not whether the application did what the person asked.
/// No key names, text or input data are inspected or retained by this policy.
public enum NativeInputBatchReceipt {
    /// A zero count proves no events were accepted. A positive incomplete
    /// count, including an impossible count, cannot prove which UI effects
    /// occurred. In neither case is a different dispatch method authorized.
    public static func requireComplete(requested: Int, accepted: UInt32, text: Bool = false) throws {
        if accepted == 0 {
            if text { throw TextInsertionError.inputRefused }
            throw InputDispatchRefusal.noEventsAccepted
        }
        // Check the signed request before conversion. Any positive acceptance
        // paired with an invalid count is uncertainty, not a clean refusal.
        guard requested > 0, UInt64(accepted) == UInt64(requested) else {
            if text { throw TextInsertionError.effectUnconfirmed }
            throw InputDispatchUncertainty.effectUnconfirmed
        }
    }

    /// The originally approved operation can request several batches (a
    /// double-click, for example). Each batch performs its own final authority
    /// check and dispatch. A failure after a previous complete dispatch makes
    /// the total requested operation uncertain. No retries, suffixes or
    /// guessed releases are produced by this helper.
    public static func executeRequestedBatches(count: Int, one: () throws -> Void) throws {
        guard count > 0 else { throw InputDispatchRefusal.noEventsAccepted }
        var dispatchedEarlier = false
        for _ in 0..<count {
            do {
                try one()
                dispatchedEarlier = true
            } catch {
                if dispatchedEarlier { throw InputDispatchUncertainty.effectUnconfirmed }
                throw error
            }
        }
    }
}
