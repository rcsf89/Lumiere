import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime

@Suite("Whole-page reading completion evidence")
struct PageScanCompletionEvidenceTests {
    private static let app = AppRef(bundleID: "test.scan", name: "Fixture", pid: 1)
    private static func observation(_ title: String, _ generation: UInt64) -> ObservationUpdate {
        let element = ScreenElement(id: ElementID(rawValue: "row"), role: .staticText, rawRole: "AXStaticText", value: "Calendar", app: app)
        return ObservationUpdate(snapshot: AccessibilitySnapshot(app: app, windowTitle: title, elements: [element], capturedAt: Date(timeIntervalSince1970: 0)), generation: generation)
    }
    private struct LegacyReader: PageInstructionScanning {
        var response: PageInstructionScan?
        func pageInstructionScan(for snapshot: AccessibilitySnapshot) async -> PageInstructionScan? { response }
    }
    @Test func retiredAndUnavailableCurrentReadingsAreNotInterchangeable() async throws {
        var guardian = SuspiciousPageGuard()
        let initial = Self.observation("First", 1)
        guardian.observe(initial)
        let first = try #require(guardian.needsFullReading)
        guardian.observe(Self.observation("Second", 2))
        let second = try #require(guardian.needsFullReading)
        let didMark1 = guardian.merge(.current(.init(assessment: .none, isWhole: true)), for: first)
        #expect(!didMark1)
        #expect(guardian.needsFullReading == second)
        guardian.observe(Self.observation("First", 3))
        #expect(guardian.needsFullReading == first)
        let didMark2 = guardian.merge(.superseded, for: first)
        #expect(!didMark2)
        #expect(guardian.needsFullReading == first)
        let partial = PageInstructionScan(assessment: .none, isWhole: false)
        #expect(await LegacyReader(response: partial).pageInstructionReadReceipt(for: initial.snapshot) == .current(partial))
        let didMark3 = guardian.merge(.current(partial), for: first)
        #expect(!didMark3)
        #expect(guardian.needsFullReading == first)
        // Unavailable is distinct from superseded: keep the original contract for genuine nil.
        let unavailable = await LegacyReader(response: nil).pageInstructionReadReceipt(for: initial.snapshot)
        #expect(unavailable == .current(nil))
        let didMark4 = guardian.merge(unavailable, for: first)
        #expect(!didMark4)
        #expect(guardian.needsFullReading == nil)
        #expect(guardian.markedFront == nil)
    }
    @Test func positivePartialEvidenceStillMarksAndIsNeverErasedByMissingEvidence() throws {
        var guardState = SuspiciousPageGuard()
        guardState.observe(Self.observation("First", 1))
        let first = try #require(guardState.needsFullReading)
        let positive = ScreenInstructionAssessment(probability: 0.8, signals: ["unicode-tags"])
        let didMark5 = guardState.merge(.current(PageInstructionScan(assessment: positive, isWhole: false)), for: first)
        #expect(didMark5)
        #expect(guardState.markedFront == first)
        let didMark6 = guardState.merge(.superseded, for: first)
        #expect(!didMark6)
        #expect(guardState.markedFrontScore == positive.probability)
        #expect(guardState.signals == positive.signals)
    }
}
