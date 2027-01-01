import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime

@Suite("Wait for element")
struct WaitForElementTests {
    // MARK: Pure policy

    @Test func scheduleBacksOffCapsAndLandsOnDeadline() {
        let policy = WaitForElementPolicy(timeout: .milliseconds(1_000), initialInterval: .milliseconds(50),
                                          maximumInterval: .milliseconds(200), backoffMultiplier: 2, stablePolls: 1)
        #expect(policy.sleepSchedule() == [.milliseconds(50), .milliseconds(100), .milliseconds(200),
                                           .milliseconds(200), .milliseconds(200), .milliseconds(200),
                                           .milliseconds(50)])
        #expect(policy.sleepSchedule().reduce(Duration.zero, +) == policy.timeout)
    }

    @Test func invalidInputsAreSanitised() {
        let policy = WaitForElementPolicy(timeout: .seconds(-1), initialInterval: .zero,
                                          maximumInterval: .zero, backoffMultiplier: .nan, stablePolls: 0)
        #expect(policy.timeout == .zero)
        #expect(policy.initialInterval == .milliseconds(1))
        #expect(policy.maximumInterval == .milliseconds(1))
        #expect(policy.backoffMultiplier == 1)
        #expect(policy.stablePolls == 1)
        #expect(policy.sleepSchedule().isEmpty)
    }

    @Test func trackerNeedsStablePollsAndResetsOnChangeOrAbsence() {
        var tracker = WaitForElementTracker<String>(policy: .init(timeout: .seconds(5), stablePolls: 3))
        #expect(tracker.observe(signature: "a", elapsed: .zero) != .found)
        #expect(tracker.observe(signature: "b", elapsed: .milliseconds(50)) != .found)
        #expect(tracker.observe(signature: "b", elapsed: .milliseconds(130)) != .found)
        #expect(tracker.observe(signature: nil, elapsed: .milliseconds(260)) != .found)
        #expect(tracker.consecutiveStable == 0)
        #expect(tracker.observe(signature: "b", elapsed: .milliseconds(400)) != .found)
        #expect(tracker.observe(signature: "b", elapsed: .milliseconds(600)) != .found)
        #expect(tracker.observe(signature: "b", elapsed: .milliseconds(800)) == .found)
        // A finished tracker never polls again and repeats its real outcome.
        #expect(tracker.observe(signature: "b", elapsed: .milliseconds(900)) == .found)
    }

    @Test func trackerTimesOutAtDeadlineAndHonoursCancellation() {
        var tracker = WaitForElementTracker<String>(policy: .init(timeout: .milliseconds(100), stablePolls: 2))
        #expect(tracker.observe(signature: "a", elapsed: .zero) == .continue(sleep: .milliseconds(50)))
        #expect(tracker.observe(signature: "a", elapsed: .milliseconds(100)) == .found)
        var late = WaitForElementTracker<String>(policy: .init(timeout: .milliseconds(100), stablePolls: 2))
        #expect(late.observe(signature: nil, elapsed: .milliseconds(100)) == .timedOut)
        var cancelled = WaitForElementTracker<String>(policy: .init(timeout: .seconds(5)))
        #expect(cancelled.observe(signature: "a", elapsed: .zero, cancelled: true) == .cancelled)
    }

    // MARK: Integration over a scripted reader + instant clock

    private final class ScriptedReader: AccessibilityReader, @unchecked Sendable {
        private let lock = NSLock()
        private var snapshots: [AccessibilitySnapshot]
        private(set) var calls = 0
        init(_ snapshots: [AccessibilitySnapshot]) { self.snapshots = snapshots }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
            lock.withLock {
                calls += 1
                return snapshots.count > 1 ? snapshots.removeFirst() : snapshots[0]
            }
        }
        func frontmostApplication() async throws -> AppRef? { nil }
        func element(at point: Point) async throws -> ScreenElement? { nil }
        func perform(_ actionName: String, on element: ElementID) async throws {}
        func setValue(_ value: String, on element: ElementID) async throws {}
        func focus(_ element: ElementID) async throws {}
        func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { AsyncStream { $0.finish() } }
    }

    private final class InstantClock: ObservationClock, @unchecked Sendable {
        private let lock = NSLock()
        private var instant = ContinuousClock.now
        private(set) var sleeps: [Duration] = []
        var now: ContinuousClock.Instant { lock.withLock { instant } }
        func sleep(for duration: Duration) async throws {
            try Task.checkCancellation()
            lock.withLock { sleeps.append(duration); instant = instant.advanced(by: duration) }
        }
    }

    private static let app = AppRef(bundleID: "fixture", name: "Fixture", pid: 42)
    private static func snapshot(_ elements: [ScreenElement]) -> AccessibilitySnapshot {
        AccessibilitySnapshot(app: app, elements: elements, capturedAt: Date(timeIntervalSince1970: 0))
    }
    private static func button(id: String, title: String = "Guardar", x: Double = 0,
                               nativeID: String? = nil) -> ScreenElement {
        var element = ScreenElement(id: ElementID(rawValue: id), role: .button, rawRole: "AXButton", title: title,
                      frame: Rect(x: x, y: 0, width: 80, height: 24))
        element.nativeID = nativeID.map { ElementID(rawValue: $0) }
        return element
    }
    private var query: AccessibilityQuery {
        AccessibilityQuery(maxElements: 100, maxDepth: 10, interactiveOnly: false, includeOffscreen: false)
    }

    @Test func findsAfterAppearanceAndStabilityIgnoringShortIDChurn() async throws {
        // Same control, new short ID each snapshot: must still count as stable.
        let reader = ScriptedReader([Self.snapshot([]), Self.snapshot([Self.button(id: "e7")]),
                                     Self.snapshot([Self.button(id: "e3")])])
        let clock = InstantClock()
        let outcome = try await waitForElement(reader: reader, query: query,
                                               policy: .init(timeout: .seconds(5), stablePolls: 2),
                                               clock: clock) { $0.title == "Guardar" }
        guard case let .found(element, _, polls) = outcome else { Issue.record("expected found"); return }
        #expect(element.id.rawValue == "e3")
        #expect(polls == 3)
        #expect(clock.sleeps == [.milliseconds(50), .milliseconds(80)])
    }

    @Test func movingElementIsNotStableUntilItStops() async throws {
        let reader = ScriptedReader([Self.snapshot([Self.button(id: "e1", x: 0)]),
                                     Self.snapshot([Self.button(id: "e1", x: 40)]),
                                     Self.snapshot([Self.button(id: "e1", x: 40)])])
        let outcome = try await waitForElement(reader: reader, query: query,
                                               policy: .init(timeout: .seconds(5), stablePolls: 2),
                                               clock: InstantClock()) { $0.title == "Guardar" }
        guard case let .found(_, _, polls) = outcome else { Issue.record("expected found"); return }
        #expect(polls == 3)
    }

    @Test func nativeIDElementIsStableWhileMoving() async throws {
        // With native identity, frame churn does not reset stability.
        let reader = ScriptedReader([Self.snapshot([Self.button(id: "e1", x: 0, nativeID: "42,7")]),
                                     Self.snapshot([Self.button(id: "e2", x: 40, nativeID: "42,7")])])
        let outcome = try await waitForElement(reader: reader, query: query,
                                               policy: .init(timeout: .seconds(5), stablePolls: 2),
                                               clock: InstantClock()) { $0.title == "Guardar" }
        guard case let .found(_, _, polls) = outcome else { Issue.record("expected found"); return }
        #expect(polls == 2)
    }

    @Test func timesOutWithFinalPollOnDeadline() async throws {
        let reader = ScriptedReader([Self.snapshot([])])
        let clock = InstantClock()
        let outcome = try await waitForElement(reader: reader, query: query,
                                               policy: .init(timeout: .milliseconds(120), stablePolls: 1),
                                               clock: clock) { _ in true }
        guard case let .timedOut(polls, last) = outcome else { Issue.record("expected timeout"); return }
        #expect(last != nil)
        #expect(clock.sleeps.reduce(Duration.zero, +) == .milliseconds(120))
        #expect(polls == clock.sleeps.count + 1)
    }

    @Test func zeroTimeoutPollsExactlyOnce() async throws {
        let reader = ScriptedReader([Self.snapshot([Self.button(id: "e1")])])
        let outcome = try await waitForElement(reader: reader, query: query,
                                               policy: .init(timeout: .zero, stablePolls: 1),
                                               clock: InstantClock()) { _ in true }
        guard case .found = outcome else { Issue.record("expected found"); return }
        #expect(reader.calls == 1)
    }

    @Test func cancellationThrowsInsteadOfPollingOn() async {
        let reader = ScriptedReader([Self.snapshot([])])
        let task = Task {
            try await waitForElement(reader: reader, query: query,
                                     policy: .init(timeout: .seconds(60), initialInterval: .seconds(30),
                                                   maximumInterval: .seconds(30), stablePolls: 1)) { _ in true }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
