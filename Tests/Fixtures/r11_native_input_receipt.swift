import Foundation

@main
struct NativeInputReceiptSmoke {
    static func main() {
        var assertions = 0
        func check(_ condition: @autoclosure () -> Bool) {
            precondition(condition(), "native receipt assertion \(assertions + 1)")
            assertions += 1
        }
        func classify(_ requested: Int, _ accepted: UInt32, text: Bool) -> String {
            do {
                try NativeInputBatchReceipt.requireComplete(requested: requested, accepted: accepted, text: text)
                return "dispatch"
            } catch InputDispatchRefusal.noEventsAccepted, TextInsertionError.inputRefused {
                return "none"
            } catch InputDispatchUncertainty.effectUnconfirmed, TextInsertionError.effectUnconfirmed {
                return "unknown"
            } catch { return "unexpected" }
        }
        for text in [false, true] {
            for requested in [-1, 0, 1, 2, 4, 17] {
                check(classify(requested, 0, text: text) == "none")
            }
            for (requested, accepted): (Int, UInt32) in [(2, 1), (4, 1), (4, 2), (4, 3), (4, 5), (1, 2), (0, 1), (-1, 1), (17, 16)] {
                check(classify(requested, accepted, text: text) == "unknown")
            }
            for count in [1, 2, 4, 17] {
                check(classify(count, UInt32(count), text: text) == "dispatch")
            }
        }
        let terminal: [Error] = [
            InputDispatchRefusal.noEventsAccepted,
            InputDispatchRefusal.hostUnavailable,
            InputDispatchRefusal.windowChanged,
            CancellationError(),
            InputDispatchUncertainty.effectUnconfirmed,
        ]
        for error in terminal {
            for failureAt in [1, 2, 3] {
                var attempts = 0
                var observed: (any Error)?
                do {
                    try NativeInputBatchReceipt.executeRequestedBatches(count: 4) {
                        attempts += 1
                        if attempts == failureAt { throw error }
                    }
                } catch { observed = error }
                check(attempts == failureAt)
                if failureAt > 1 {
                    check(observed as? InputDispatchUncertainty == .effectUnconfirmed)
                } else if let refusal = error as? InputDispatchRefusal {
                    check(observed as? InputDispatchRefusal == refusal)
                } else if error is CancellationError {
                    check(observed is CancellationError)
                } else {
                    check(observed as? InputDispatchUncertainty == .effectUnconfirmed)
                }
            }
        }
        var attempts = 0
        do {
            try NativeInputBatchReceipt.executeRequestedBatches(count: 0) { attempts += 1 }
            preconditionFailure("empty batch should refuse")
        } catch { check(error as? InputDispatchRefusal == .noEventsAccepted) }
        check(attempts == 0)
        do {
            try NativeInputBatchReceipt.executeRequestedBatches(count: 3) { attempts += 1 }
            check(attempts == 3)
        } catch { preconditionFailure("fully accepted explicit batches must not refuse") }
        print("\(assertions) actual native-input receipt assertions passed (no OS input)")
    }
}
