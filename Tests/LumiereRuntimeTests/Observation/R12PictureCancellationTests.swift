import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime

/// Actual observer regression. Only fake tree and picture values; a cancelled
/// request must retire its own prefetched picture even if a different reader
/// never cooperates. No desktop, WIC, microphone or provider is accessed.
@Suite("R12 optional observer picture cancellation")
struct R12PictureCancellationTests {
    private final class Signal: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        private var waiter: CheckedContinuation<Void, Never>?
        // Deliberately non-cooperative: waiting does not observe Task cancellation.
        func wait() async {
            await withCheckedContinuation { continuation in
                let immediate = lock.withLock {
                    guard !fired else { return true }
                    precondition(waiter == nil); waiter = continuation; return false
                }
                if immediate { continuation.resume() }
            }
        }
        func fire() {
            let pending = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                fired = true
                defer { waiter = nil }
                return waiter
            }
            pending?.resume()
        }
    }
    // Entry/exit events must remain cancellable if a fixture fails to reach
    // its stage; only the explicitly held native/reader release is noncooperative.
    private final class Event: @unchecked Sendable {
        private let pair = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        func wait() async throws {
            var iterator = pair.stream.makeAsyncIterator()
            guard await iterator.next() != nil else { throw CancellationError() }
        }
        func fire() { pair.continuation.yield(()); pair.continuation.finish() }
    }
    private final class Reader: AccessibilityReader, @unchecked Sendable {
        let entered = Event(), release = Signal()
        let app = AppRef(name: "Synthetic editor", pid: 70)
        private let lock = NSLock()
        private var counts = 0
        func frontmostApplication() async throws -> AppRef? { app }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
            let first = lock.withLock { counts += 1; return counts == 1 }
            if first { entered.fire(); await release.wait() } // deliberately non-cooperative
            return AccessibilitySnapshot(app: app, elements: [], capturedAt: Date())
        }
        func element(at point: Point) async throws -> ScreenElement? { nil }
        func perform(_ actionName: String, on element: ElementID) async throws {}
        func setValue(_ value: String, on element: ElementID) async throws {}
        func focus(_ element: ElementID) async throws {}
        func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { AsyncStream { $0.finish() } }
    }
    private final class Picture: ScreenSource, @unchecked Sendable {
        let entered = Event(), release = Signal(), exited = Event()
        private let lock = NSLock()
        private var cancellations = 0, lateReads = 0
        let isCaptureAllowed: Bool
        init(allowed: Bool = true) { isCaptureAllowed = allowed }
        var cancelledCount: Int { lock.withLock { cancellations } }
        var readCount: Int { lock.withLock { lateReads } }
        func displays() async throws -> [DisplayInfo] { [] }
        func capture(_ config: CaptureConfiguration) async throws -> ScreenFrame {
            defer { exited.fire() }
            await withTaskCancellationHandler {
                entered.fire();await release.wait()
            } onCancel: { self.lock.withLock { self.cancellations += 1 } }
            try Task.checkCancellation()
            lock.withLock { lateReads += 1 }
            return ScreenFrame(id: 1, display: DisplayID(rawValue: 1), capturedAt: Date(),
                frameInPoints: Rect(x: 0,y: 0,width: 1,height: 1),scale:1,
                image: ImagePayload(data: Data([1]), mimeType: "image/png", pixelWidth: 1, pixelHeight: 1))
        }
        func frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error> { AsyncThrowingStream { $0.finish() } }
        func setActivity(_ level: CaptureActivity) async {}
    }

    @Test(.timeLimit(.minutes(1)), arguments:[false,true])
    func cancellingInflightObservationRetiresItsPictureWhileTreeStillBlocked(stopEntireObserver: Bool) async throws {
        let reader = Reader(), source = Picture()
        let observer = ScreenObserver(accessibilityReader: reader, screenSource: source,
            configuration: .init(ownProcessID: 1, frontmostLookupTimeout: .seconds(5), pageScanQuery: nil))
        let request = Task { try await observer.currentObservation() }
        defer { request.cancel(); reader.release.fire(); source.release.fire() }
        try await reader.entered.wait(); try await source.entered.wait()
        if stopEntireObserver { await observer.stop(); request.cancel() } else { request.cancel() }
        // Waiting for the external caller guarantees its interest-removal
        // path cancelled the exact inflight parent, not an arbitrary future task.
        await #expect(throws: CancellationError.self) { _ = try await request.value }
        #expect(source.cancelledCount == 1)
        // Retire the invented image source while the unrelated tree is still
        // held. The old defer-only implementation let this child read once.
        source.release.fire();try await source.exited.wait()
        #expect(source.readCount == 0)
        reader.release.fire()
        await observer.stop()
    }

    @Test(.timeLimit(.minutes(1)), arguments:[false,true])
    func authorizedNewObservationGetsItsOwnPictureAndDisabledSourceNeverStarts(allowed: Bool) async throws {
        let reader = Reader(), source = Picture(allowed: allowed)
        reader.release.fire();source.release.fire()
        let observer = ScreenObserver(accessibilityReader: reader, screenSource: source,
            configuration: .init(snapshotReuseWindow: .zero, ownProcessID: 1, frontmostLookupTimeout: .seconds(5), pageScanQuery: nil))
        let first = try await observer.currentObservation()
        let second = try await observer.readNow()
        #expect((first.image != nil) == allowed && (second.image != nil) == allowed)
        #expect(source.readCount == (allowed ? 2 : 0))
        await observer.stop()
    }

    @Test func pictureOwnerCannotReuseACompletedOrRetiredChild() async {
        let retired = ObserverPictureTask<Int>();retired.cancel()
        #expect(retired.start { 1 } == nil)
        let completed = ObserverPictureTask<Int>()
        let task = completed.start { 7 }
        #expect(await task?.value == 7)
        #expect(completed.start { 42 } == nil)
        completed.cancel()
        #expect(completed.start { 8 } == nil)
        let next = ObserverPictureTask<Int>()
        #expect(await next.start { nil }?.value == nil)
        next.cancel()
        let fresh = ObserverPictureTask<Int>()
        #expect(await fresh.start { 93 }?.value == 93)
        fresh.cancel()
    }
}
