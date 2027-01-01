import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Native window-bound whole-page scans")
struct BoundPageInstructionScanTests {
    typealias Fixtures = PageInstructionSourceContextTests
    private final class NativeReader: AccessibilityReader, ForegroundPageInstructionReader, Sendable {
        struct State: Sendable {
            var active: WindowCaptureIdentity?
            var title: String?
            var results: [ForegroundPageInstructionSnapshot]
            var requests: [(AccessibilityQuery, WindowCaptureIdentity)] = []
            var genericCalls = 0
            var lastPermit: (@Sendable () -> Bool)?
        }
        let state: PortableLock<State>
        let requiresBoundInstructionWindow: Bool
        let ordinary: AccessibilitySnapshot
        let pauseAfterStarting: (@Sendable (Int) async -> Void)?
        init(_ results: [ForegroundPageInstructionSnapshot], active: WindowCaptureIdentity? = Fixtures.firstWindow,
             title: String? = "Calendar", requiresBound: Bool = true, ordinary: AccessibilitySnapshot? = nil,
             pauseAfterStarting: (@Sendable (Int) async -> Void)? = nil) {
            self.ordinary = ordinary ?? Fixtures.page(window: Fixtures.firstWindow)
            self.pauseAfterStarting = pauseAfterStarting
            state = PortableLock(initialState: State(active: active, title: title, results: results)); requiresBoundInstructionWindow = requiresBound
        }
        func instructionWindowIsCurrent(_ window: WindowCaptureIdentity, matchingTitle: String?) -> Bool {
            state.withLock { $0.active == window && (matchingTitle == nil || matchingTitle == $0.title) }
        }
        func fullInstructionSnapshot(_ query: AccessibilityQuery, in window: WindowCaptureIdentity,
                                     whileAllowed: @escaping @Sendable () -> Bool) async -> ForegroundPageInstructionSnapshot {
            // Capture the reply on entry: a suspended fake native provider can return it even after revocation.
            let (known, ordinal): (ForegroundPageInstructionSnapshot, Int) = state.withLock { s in
                s.requests.append((query, window)); s.lastPermit = whileAllowed
                guard whileAllowed(), !s.results.isEmpty else { return (.superseded, s.requests.count) }
                return (s.results.removeFirst(), s.requests.count)
            }
            if let pauseAfterStarting { await pauseAfterStarting(ordinal) }
            return known
        }
        func frontmostApplication() async throws -> AppRef? { Fixtures.app }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
            state.withLock { $0.genericCalls += 1 }
            return ordinary
        }
        func element(at point: Point) async throws -> ScreenElement? { nil }
        func perform(_ actionName: String, on element: ElementID) async throws {}
        func setValue(_ value: String, on element: ElementID) async throws {}
        func focus(_ element: ElementID) async throws {}
        func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { AsyncStream { $0.finish() } }
    }

    @Test func nativeScanKeepsTheOriginalFullQueryAndNeverFallsBackToTheLargestProcessWindow() async throws {
        let snapshot = Fixtures.page(window: Fixtures.firstWindow)
        let reader = NativeReader([.read(snapshot)])
        let base = try #require(ScreenObserverConfiguration().pageScanQuery)
        let observer = ScreenObserver(accessibilityReader: reader, screenSource: FakeScreenSource(), configuration: ScreenObserverConfiguration(ownProcessID: -1, pageScanQuery: base))
        let read = await observer.pageInstructionScan(for: snapshot)
        #expect(read?.isWhole == true)
        let requests = reader.state.withLock { $0.requests }
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        var expected = base; expected.app = Fixtures.app; expected.record = .nothing; expected.sweep = try #require(request.0.sweep)
        #expect(request.0 == expected)
        #expect(request.1 == Fixtures.firstWindow)
        #expect(reader.state.withLock { $0.genericCalls } == 0)
        #expect(reader.state.withLock { $0.lastPermit }?() == false)
        await observer.stop()
    }

    @Test func missingOrChangedMetadataNeverCertifiesAnUnrelatedNativeTree() async {
        let request = Fixtures.page(window: Fixtures.firstWindow, fingerprint: 12)
        let changedFrame = WindowCaptureIdentity(pid: Fixtures.app.pid, token: Fixtures.firstWindow.token, frame: Rect(x: 0, y: 0, width: 900, height: 600))
        let otherApp = AppRef(bundleID: Fixtures.app.bundleID, name: "Fixture", pid: 118)
        let wrong = [Fixtures.page(window: Fixtures.otherWindow, fingerprint: 12), Fixtures.page(window: changedFrame, fingerprint: 12),
                     Fixtures.page(owner: otherApp, window: Fixtures.firstWindow, fingerprint: 12), Fixtures.page(window: nil, fingerprint: 12),
                     Fixtures.page("Other", window: Fixtures.firstWindow, fingerprint: 12), Fixtures.page(window: Fixtures.firstWindow, fingerprint: 13)]
        for tree in wrong {
            let reader = NativeReader([.read(tree)]), observer = Fixtures.observer(reader)
            #expect(await observer.pageInstructionReadReceipt(for: request) == .superseded)
            #expect(reader.state.withLock { $0.genericCalls } == 0)
            await observer.stop()
        }
        let protected = NativeReader([]), observer = Fixtures.observer(protected)
        #expect(await observer.pageInstructionReadReceipt(for: Fixtures.page()) == .superseded)
        #expect(protected.state.withLock { $0.genericCalls } == 0)
        #expect(protected.state.withLock { $0.requests.count } == 0)
        await observer.stop()
    }

    @Test func cachedReadIsNotReturnedAfterForegroundChangeAndMustBeReadAgainOnReturn() async {
        let wanted = Fixtures.page(window: Fixtures.firstWindow)
        let refreshed = Fixtures.page(window: Fixtures.firstWindow, withTag: true)
        let reader = NativeReader([.read(wanted), .read(refreshed)]), observer = Fixtures.observer(reader)
        #expect(await observer.pageInstructionScan(for: wanted)?.isWhole == true)
        #expect(await observer.pageInstructionScan(for: wanted)?.isWhole == true)
        #expect(reader.state.withLock { $0.requests.count } == 1)
        reader.state.withLock { $0.active = Fixtures.otherWindow }
        #expect(await observer.pageInstructionReadReceipt(for: wanted) == .superseded)
        reader.state.withLock { $0.active = Fixtures.firstWindow }
        #expect(await observer.pageInstructionScan(for: wanted)?.assessment.signals == ["unicode-tags"])
        #expect(reader.state.withLock { $0.requests.count } == 2)
        reader.state.withLock { $0.title = "Other" }
        #expect(await observer.pageInstructionReadReceipt(for: wanted) == .superseded)
        #expect(reader.state.withLock { $0.genericCalls } == 0)
        await observer.stop()
    }

    @Test func knownCurrentUnavailableAndSupersededStillHaveDifferentMeanings() async {
        let wanted = Fixtures.page(window: Fixtures.firstWindow)
        for (result, expected) in [(ForegroundPageInstructionSnapshot.unavailable, PageInstructionReadReceipt.current(nil)), (.superseded, .superseded)] {
            let reader = NativeReader([result]), observer = Fixtures.observer(reader)
            #expect(await observer.pageInstructionReadReceipt(for: wanted) == expected)
            await observer.stop()
        }
    }

    @Test func aSameTitleNativeReceiptFromBeforeTheSwitchCannotMarkOrCompleteTheCurrentWindow() throws {
        var guardState = SuspiciousPageGuard()
        let first = Fixtures.page(window: Fixtures.firstWindow), second = Fixtures.page(window: Fixtures.otherWindow)
        guardState.observe(ObservationUpdate(snapshot: first, generation: 1))
        let doc = try #require(guardState.needsFullReading)
        guardState.observe(ObservationUpdate(snapshot: second, generation: 2))
        let signal = ScreenInstructionAssessment(probability: 0.8, signals: ["unicode-tags"])
        let result = PageInstructionReadReceipt.current(PageInstructionScan(assessment: signal, isWhole: true))
        let oldMarked = guardState.merge(result, for: doc, from: PageInstructionReadContext(first))
        #expect(!oldMarked); #expect(guardState.needsFullReading == doc); #expect(guardState.markedFront == nil)
        let marked = guardState.merge(result, for: doc, from: PageInstructionReadContext(second))
        #expect(marked); #expect(guardState.markedFrontScore == 0.8)
        // Bound completion receipts cannot erase a protective mark.
        guardState.observe(ObservationUpdate(snapshot: second, generation: 3))
        #expect(guardState.markedFrontScore == 0.8)
    }
    @Test(arguments: [false, true]) func aNonCooperativeNativeReadCannotConfirmAfterStopOrSwitch(stop: Bool) async throws {
        let started = LoopLatch()
        let desired = Fixtures.page(window: Fixtures.firstWindow, withTag: true)
        let reader = NativeReader([.read(desired)], pauseAfterStarting: { _ in await started.enterAndWait() })
        let observer = Fixtures.observer(reader)
        let work = Task { await observer.pageInstructionReadReceipt(for: desired) }
        let entered = await started.waitUntilEntered()
        #expect(entered)
        guard entered else { await started.open(); await observer.stop(); _ = await work.value; return }
        let permit = try #require(reader.state.withLock { $0.lastPermit })
        #expect(permit())
        if stop {
            await observer.stop()
            // The token is revoked immediately; the synthetic native worker is still parked.
            #expect(!permit())
        } else {
            reader.state.withLock { $0.active = Fixtures.otherWindow }
        }
        await started.open()
        #expect(await work.value == .superseded)
        #expect(!permit())
        #expect(reader.state.withLock { $0.genericCalls } == 0)
        await observer.stop()
    }

    @Test func aSameTitleChangeWithoutContentProofDoesNotClearAProtectiveMark() throws {
        let first = Fixtures.page(window: Fixtures.firstWindow), another = Fixtures.page(window: Fixtures.otherWindow)
        var guardState = SuspiciousPageGuard()
        guardState.observe(ObservationUpdate(snapshot: first, generation: 1))
        let doc = try #require(guardState.needsFullReading)
        let hidden = PageInstructionScan(assessment: .init(probability: 0.8, signals: ["unicode-tags"]), isWhole: true)
        let marked = guardState.merge(.current(hidden), for: doc, from: PageInstructionReadContext(first))
        #expect(marked)
        // One HWND changed; neither snapshot has page-content identity. A current clean short view
        // does not cancel the mark. A stale/partial result cannot remove it either.
        guardState.observe(ObservationUpdate(snapshot: another, generation: 2))
        #expect(guardState.markedFrontScore == 0.8)
        let partial = PageInstructionScan(assessment: .none, isWhole: false)
        _ = guardState.merge(.current(partial), for: doc, from: PageInstructionReadContext(another))
        _ = guardState.merge(.superseded, for: doc, from: PageInstructionReadContext(first))
        #expect(guardState.markedFrontScore == 0.8)
    }

    @Test func aBoundBackgroundPartKeepsItsSweepAndCannotCompleteThePreviousWindowAfterASwitch() async throws {
        let first = Fixtures.page(window: Fixtures.firstWindow)
        var partial = first; partial.truncated = true
        let actualLate = Fixtures.page(window: Fixtures.firstWindow, withTag: true)
        let started = LoopLatch()
        let reader = NativeReader([.read(partial), .read(actualLate)], ordinary: first,
                                 pauseAfterStarting: { ordinal in if ordinal == 2 { await started.enterAndWait() } })
        let clock = SteppedObservationClock()
        let observer = ScreenObserver(accessibilityReader: reader, screenSource: FakeScreenSource(),
                                      configuration: ScreenObserverConfiguration(ownProcessID: -1), observationClock: clock)
        let bounded = try await observer.currentDetailedObservation().update.snapshot
        #expect(await observer.pageInstructionScan(for: bounded)?.isWhole == false)
        let entered = await clock.run { await started.waitUntilEntered() }
        #expect(entered)
        guard entered else { await started.open(); await observer.stop(); return }
        let requests = reader.state.withLock { $0.requests }
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.1 == Fixtures.firstWindow })
        #expect(Set(requests.compactMap { $0.0.sweep }).count == 1)
        reader.state.withLock { $0.active = Fixtures.otherWindow }
        await started.open()
        #expect(await observer.pageInstructionReadReceipt(for: bounded) == .superseded)
        #expect(reader.state.withLock { $0.genericCalls } == 1) // Only the requested ordinary bounded foreground tree.
        await observer.stop()
    }

    @Test func boundPartsKeepTheOrdinaryPartialAndPositiveAccumulationSemantics() async throws {
        let first = Fixtures.page(window: Fixtures.firstWindow), tagged = Fixtures.page(window: Fixtures.firstWindow, withTag: true)
        var partial = tagged; partial.truncated = true
        let reader = NativeReader([.read(partial), .read(first)], ordinary: first)
        let clock = SteppedObservationClock()
        let observer = ScreenObserver(accessibilityReader: reader, screenSource: FakeScreenSource(),
                                      configuration: ScreenObserverConfiguration(ownProcessID: -1), observationClock: clock)
        let bounded = try await observer.currentDetailedObservation().update.snapshot
        let short = await observer.pageInstructionScan(for: bounded)
        #expect(short?.isWhole == false)
        #expect(short?.assessment.signals == ["unicode-tags"])
        let done = await clock.run { await SignalWait.poll { await observer.pageInstructionScan(for: bounded)?.isWhole == true } }
        #expect(done)
        #expect(await observer.pageInstructionScan(for: bounded)?.assessment.signals == ["unicode-tags"])
        #expect(reader.state.withLock { $0.requests.count } == 2)
        #expect(reader.state.withLock { $0.genericCalls } == 1)
        await observer.stop()
    }

    @Test func lateSameTitleOwnerCannotEvictTheSuccessfulReplacementSweep() async throws {
        let older = Fixtures.page(window: Fixtures.firstWindow, withTag: true)
        let newer = Fixtures.page(window: Fixtures.otherWindow)
        let latch = LoopLatch()
        let reader = NativeReader([.read(older), .read(newer)], pauseAfterStarting: { n in
            if n == 1 { await latch.enterAndWait() }
        })
        let observer = Fixtures.observer(reader)
        let late = Task { await observer.pageInstructionReadReceipt(for: older) }
        let entered = await latch.waitUntilEntered()
        #expect(entered)
        guard entered else { await latch.open(); await observer.stop(); _ = await late.value; return }
        let oldPermit = try #require(reader.state.withLock { $0.lastPermit })
        reader.state.withLock { $0.active = Fixtures.otherWindow }
        let current = await observer.pageInstructionScan(for: newer)
        #expect(current?.isWhole == true)
        #expect(current?.assessment == ScreenInstructionAssessment.none)
        #expect(!oldPermit())
        await latch.open()
        #expect(await late.value == .superseded)
        #expect(await observer.pageInstructionScan(for: newer) == current)
        let receipts = reader.state.withLock { $0.requests }
        #expect(receipts.map { $0.1 } == [Fixtures.firstWindow, Fixtures.otherWindow])
        #expect(Set(receipts.compactMap { $0.0.sweep }).count == 2)
        #expect(reader.state.withLock { $0.genericCalls } == 0)
        await observer.stop()
    }

}
