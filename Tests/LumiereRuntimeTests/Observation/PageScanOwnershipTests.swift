import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Pending whole-page read ownership")
struct PageScanOwnershipTests {
    // A native reader is allowed to ignore cancellation until it returns. This synthetic gate
    // guarantees the first request is suspended; other pages finish immediately. No sleeps,
    // real UI, injected actions, or page text are needed.
    private actor FirstRead {
        var started = false
        var cancelledAtReturn = false
        private var entryWaiter: CheckedContinuation<Void, Never>?
        private var release: CheckedContinuation<Void, Never>?

        func pauseOnce() async {
            guard !started else { return }
            started = true
            await withCheckedContinuation { continuation in
                release = continuation
                entryWaiter?.resume(); entryWaiter = nil
            }
            cancelledAtReturn = Task.isCancelled
        }
        func waitUntilFirstEnters() async {
            if started { return }
            await withCheckedContinuation { entryWaiter = $0 }
        }
        func finish() { release?.resume(); release = nil }
    }

    private static func page(_ number: Int32) -> AccessibilitySnapshot {
        let app = AppRef(bundleID: "test.scan.\(number)", name: "Fixture", pid: number)
        return AccessibilitySnapshot(app: app, windowTitle: "Fixture \(number)", elements: [], capturedAt: Date(timeIntervalSince1970: 0))
    }
    private final class Reader: AccessibilityReader, Sendable {
        let gate = FirstRead()
        func frontmostApplication() async throws -> AppRef? { PageScanOwnershipTests.page(1).app }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
            let id = query.app?.pid ?? 1
            if id == 1 { await gate.pauseOnce() }
            return PageScanOwnershipTests.page(id)
        }
        func element(at point: Point) async throws -> ScreenElement? { nil }
        func perform(_ actionName: String, on element: ElementID) async throws {}
        func setValue(_ value: String, on element: ElementID) async throws {}
        func focus(_ element: ElementID) async throws {}
        func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { AsyncStream { $0.finish() } }
    }
    private static func observer(_ reader: Reader) -> ScreenObserver {
        ScreenObserver(accessibilityReader: reader, screenSource: FakeScreenSource(), configuration: ScreenObserverConfiguration(ownProcessID: -1))
    }

    @Test(arguments: [false, true]) func anEvictedFirstReadNeverBecomesACurrentReceipt(reopenSameDocument: Bool) async {
        let reader = Reader(), observer = Self.observer(reader), first = Self.page(1)
        let oldWaiter = Task { await observer.pageInstructionScan(for: first) }
        await reader.gate.waitUntilFirstEnters()
        // Fill the default eight-entry cache with distinct synthetic document keys.
        for id: Int32 in 2...9 {
            let fresh = await observer.pageInstructionScan(for: Self.page(id))
            #expect(fresh?.isWhole == true)
        }
        if reopenSameDocument {
            let fresh = await observer.pageInstructionScan(for: first)
            #expect(fresh?.isWhole == true)
        }
        await reader.gate.finish()
        #expect(await oldWaiter.value == nil)
        #expect(await reader.gate.cancelledAtReturn)
        await observer.stop()
    }

    @Test func cancellingOneWaiterDoesNotCancelTheSharedReadForAnotherWaiter() async {
        let reader = Reader(), observer = Self.observer(reader), page = Self.page(1)
        let first = Task { await observer.pageInstructionScan(for: page) }
        await reader.gate.waitUntilFirstEnters()
        let second = Task { await observer.pageInstructionScan(for: page) }
        first.cancel()
        await reader.gate.finish()
        #expect(await first.value == nil)
        #expect(await second.value?.isWhole == true)
        #expect(await reader.gate.cancelledAtReturn == false)
        await observer.stop()
    }

    @Test func theNativeTypedReceiptDistinguishesRetiredFromGenuinelyUnavailable() async {
        let reader = Reader(), observer = Self.observer(reader), page = Self.page(1)
        let pending = Task { await (observer as any PageInstructionScanning).pageInstructionReadReceipt(for: page) }
        await reader.gate.waitUntilFirstEnters()
        for id: Int32 in 2...9 { _ = await observer.pageInstructionScan(for: Self.page(id)) }
        _ = await observer.pageInstructionScan(for: page)
        await reader.gate.finish()
        #expect(await pending.value == .superseded)
        #expect(await observer.pageInstructionReadReceipt(for: page) == .current(.init(assessment: .none, isWhole: true)))
        await observer.stop()
        #expect(await observer.pageInstructionReadReceipt(for: page) == .superseded)
        let off = ScreenObserver(accessibilityReader: Reader(), screenSource: FakeScreenSource(), configuration: ScreenObserverConfiguration(ownProcessID: -1, pageScanQuery: nil))
        #expect(await off.pageInstructionReadReceipt(for: page) == .current(nil))
        await off.stop()
    }

    @Test func stoppingDropsPendingReceiptEvenIfTheReaderReturnsAfterStop() async {
        let reader = Reader(), observer = Self.observer(reader)
        let task = Task { await observer.pageInstructionScan(for: Self.page(1)) }
        await reader.gate.waitUntilFirstEnters()
        await observer.stop()
        await reader.gate.finish()
        #expect(await task.value == nil)
        #expect(await reader.gate.cancelledAtReturn)
    }
}
