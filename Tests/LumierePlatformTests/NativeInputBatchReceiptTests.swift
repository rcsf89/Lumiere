import Foundation
import Testing
import LumierePlatform

@Suite("Native input batch receipts, no OS input")
struct NativeInputBatchReceiptTests {
    @Test(arguments: [-1, 0, 1, 2, 4, 17])
    func zeroAcceptedIsProvenRefusal(_ count: Int) {
        #expect(throws: InputDispatchRefusal.noEventsAccepted) {
            try NativeInputBatchReceipt.requireComplete(requested: count, accepted: 0)
        }
        #expect(throws: TextInsertionError.inputRefused) {
            try NativeInputBatchReceipt.requireComplete(requested: count, accepted: 0, text: true)
        }
    }

    @Test(arguments: [(2, UInt32(1)), (4, UInt32(1)), (4, UInt32(2)), (4, UInt32(3)),
                      (4, UInt32(5)), (1, UInt32(2)), (0, UInt32(1)), (-1, UInt32(1)), (17, UInt32(16))])
    func positiveIncompleteOrMalformedReceiptIsUncertain(_ requested: Int, _ accepted: UInt32) {
        #expect(throws: InputDispatchUncertainty.effectUnconfirmed) {
            try NativeInputBatchReceipt.requireComplete(requested: requested, accepted: accepted)
        }
        #expect(throws: TextInsertionError.effectUnconfirmed) {
            try NativeInputBatchReceipt.requireComplete(requested: requested, accepted: accepted, text: true)
        }
    }

    @Test(arguments: [1, 2, 4, 17])
    func exactCountIsDispatchReceiptOnly(_ count: Int) throws {
        try NativeInputBatchReceipt.requireComplete(requested: count, accepted: UInt32(count))
        try NativeInputBatchReceipt.requireComplete(requested: count, accepted: UInt32(count), text: true)
    }

    private enum Failure: CaseIterable, Sendable {
        case noEvents, host, window, cancelled, partial
        func throwNow() throws {
            switch self {
            case .noEvents: throw InputDispatchRefusal.noEventsAccepted
            case .host: throw InputDispatchRefusal.hostUnavailable
            case .window: throw InputDispatchRefusal.windowChanged
            case .cancelled: throw CancellationError()
            case .partial: throw InputDispatchUncertainty.effectUnconfirmed
            }
        }
    }

    @Test(arguments: Failure.allCases)
    private func firstFailureIsNotRetriedOrReclassified(_ failure: Failure) {
        var attempts = 0
        do {
            try NativeInputBatchReceipt.executeRequestedBatches(count: 3) {
                attempts += 1
                try failure.throwNow()
            }
            Issue.record("The first failure must terminate the batch")
        } catch {
            switch failure {
            case .noEvents: #expect(error as? InputDispatchRefusal == .noEventsAccepted)
            case .host: #expect(error as? InputDispatchRefusal == .hostUnavailable)
            case .window: #expect(error as? InputDispatchRefusal == .windowChanged)
            case .cancelled: #expect(error is CancellationError)
            case .partial: #expect(error as? InputDispatchUncertainty == .effectUnconfirmed)
            }
        }
        #expect(attempts == 1)
    }

    @Test(arguments: Failure.allCases)
    private func laterFailureAfterAnAcceptedBatchCannotClaimNoEffect(_ failure: Failure) {
        var attempts = 0
        #expect(throws: InputDispatchUncertainty.effectUnconfirmed) {
            try NativeInputBatchReceipt.executeRequestedBatches(count: 3) {
                attempts += 1
                if attempts == 2 { try failure.throwNow() }
            }
        }
        #expect(attempts == 2) // no third dispatch, no retry or inferred recovery
    }

    @Test func exactRequestedNumberOfBatchesAndNoEmptyBatch() throws {
        var attempts = 0
        #expect(throws: InputDispatchRefusal.noEventsAccepted) {
            try NativeInputBatchReceipt.executeRequestedBatches(count: 0) { attempts += 1 }
        }
        #expect(attempts == 0)
        try NativeInputBatchReceipt.executeRequestedBatches(count: 3) { attempts += 1 }
        #expect(attempts == 3)
    }
}
