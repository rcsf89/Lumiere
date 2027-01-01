import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Full page scan source evidence")
struct PageInstructionSourceContextTests {
    static let app = AppRef(bundleID: "test.page", name: "Fixture", pid: 87)
    static let firstWindow = WindowCaptureIdentity(pid: 87, token: 300, frame: Rect(x: 0, y: 0, width: 800, height: 600))
    static let otherWindow = WindowCaptureIdentity(pid: 87, token: 301, frame: Rect(x: 100, y: 100, width: 800, height: 600))
    static func page(_ title: String? = "Calendar", owner: AppRef = app, window: WindowCaptureIdentity? = nil,
                     fingerprint: UInt64? = nil, withTag: Bool = false) -> AccessibilitySnapshot {
        let element = ScreenElement(id: ElementID(rawValue: "row"), role: .staticText, rawRole: "AXStaticText",
                                    value: withTag ? "\u{E007F}" : "Calendar", app: owner)
        var snapshot = AccessibilitySnapshot(app: owner, windowTitle: title, elements: [element],
                                            capturedAt: Date(timeIntervalSince1970: 0), pageFingerprint: fingerprint)
        snapshot.windowCaptureIdentity = window
        return snapshot
    }

    final class LegacyReader: AccessibilityReader, Sendable {
        private let state: PortableLock<(pages: [AccessibilitySnapshot], calls: [AccessibilityQuery])>
        init(_ pages: [AccessibilitySnapshot]) { state = PortableLock(initialState: (pages, [])) }
        var calls: [AccessibilityQuery] { state.withLock { $0.calls } }
        func frontmostApplication() async throws -> AppRef? { PageInstructionSourceContextTests.app }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot {
            try state.withLock { s in
                s.calls.append(query)
                guard !s.pages.isEmpty else { throw LumiereError.unsupported("Synthetic read unavailable") }
                return s.pages.removeFirst()
            }
        }
        func element(at point: Point) async throws -> ScreenElement? { nil }
        func perform(_ actionName: String, on element: ElementID) async throws {}
        func setValue(_ value: String, on element: ElementID) async throws {}
        func focus(_ element: ElementID) async throws {}
        func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { AsyncStream { $0.finish() } }
    }
    static func observer(_ reader: any AccessibilityReader) -> ScreenObserver {
        ScreenObserver(accessibilityReader: reader, screenSource: FakeScreenSource(), configuration: ScreenObserverConfiguration(ownProcessID: -1))
    }
    @Test func aLegacyProcessReadCannotBeUsedForAnotherWindowOrPID() async {
        let requested = Self.page(), otherPID = AppRef(bundleID: Self.app.bundleID, name: "Fixture", pid: 88)
        let different = [Self.page("Different"), Self.page(owner: otherPID), Self.page(owner: AppRef(bundleID: "different", name: "Fixture", pid: 87))]
        for document in different {
            let reader = LegacyReader([document]), observer = Self.observer(reader)
            #expect(await observer.pageInstructionReadReceipt(for: requested) == .superseded)
            await observer.stop()
        }
    }
    @Test func aKnownNativeTargetIsNeverReadThroughAnUnboundLegacyReader() async {
        let reader = LegacyReader([Self.page(window: Self.otherWindow, withTag: true)]), observer = Self.observer(reader)
        #expect(await observer.pageInstructionReadReceipt(for: Self.page(window: Self.firstWindow)) == .superseded)
        #expect(reader.calls.isEmpty)
        await observer.stop()
    }
    @Test func equalTitlesDoNotReuseAReadingWhenTheKnownPageFingerprintChanges() async {
        let first = Self.page(fingerprint: 1), second = Self.page(fingerprint: 2, withTag: true)
        let reader = LegacyReader([first, second]), observer = Self.observer(reader)
        #expect(await observer.pageInstructionScan(for: first)?.isWhole == true)
        #expect(await observer.pageInstructionScan(for: first)?.assessment == ScreenInstructionAssessment.none)
        let fresh = await observer.pageInstructionScan(for: second)
        #expect(fresh?.assessment.signals == ["unicode-tags"])
        #expect(reader.calls.count == 2)
        await observer.stop()
    }
    @Test func missingLegacyMetadataCannotCertifyAWholeReadButKeepsProtectiveSignals() async {
        let reader = LegacyReader([Self.page(withTag: true)]), observer = Self.observer(reader)
        let part = await observer.pageInstructionScan(for: Self.page(fingerprint: 1))
        #expect(part?.isWhole == false)
        #expect(part?.assessment.signals == ["unicode-tags"])
        await observer.stop()
    }
    @Test func aWrongKnownFingerprintDoesNotProduceAnyReceiptForTheRequestedPage() async {
        let reader = LegacyReader([Self.page(fingerprint: 8, withTag: true)]), observer = Self.observer(reader)
        #expect(await observer.pageInstructionReadReceipt(for: Self.page(fingerprint: 7)) == .superseded)
        await observer.stop()
    }
    @Test func completedDocumentsAreBoundedAndWindowOrPageIdentityChangesRequireANewFullRead() throws {
        var guardian = SuspiciousPageGuard()
        let first = Self.page(window: Self.firstWindow, fingerprint: 1)
        guardian.observe(ObservationUpdate(snapshot: first, generation: 1))
        let document = try #require(guardian.needsFullReading)
        let clean = PageInstructionScan(assessment: .none, isWhole: true)
        _ = guardian.merge(.current(clean), for: document)
        #expect(guardian.needsFullReading == nil)
        guardian.observe(ObservationUpdate(snapshot: Self.page(window: Self.otherWindow, fingerprint: 1), generation: 2))
        #expect(guardian.needsFullReading == document)
        _ = guardian.merge(.current(clean), for: document)
        guardian.observe(ObservationUpdate(snapshot: Self.page(window: Self.otherWindow, fingerprint: 2), generation: 3))
        #expect(guardian.needsFullReading == document)
        _ = guardian.merge(.current(clean), for: document)
        for i in 0..<8 {
            let page = Self.page("Ordinary \(i)")
            guardian.observe(ObservationUpdate(snapshot: page, generation: UInt64(i + 4)))
            let current = try #require(guardian.needsFullReading)
            _ = guardian.merge(.current(clean), for: current)
        }
        guardian.observe(ObservationUpdate(snapshot: Self.page(window: Self.otherWindow, fingerprint: 2), generation: 12))
        #expect(guardian.needsFullReading == document)
    }
    @Test func aWholeTreeOnlyMarkMustBeReappliedWhenReturningToItsPage() throws {
        var guardState = SuspiciousPageGuard()
        let original = Self.page("First", fingerprint: 23), other = Self.page("Other", fingerprint: 38)
        guardState.observe(ObservationUpdate(snapshot: original, generation: 1))
        let originalDoc = try #require(guardState.needsFullReading)
        let hidden = ScreenInstructionAssessment(probability: 0.8, signals: ["unicode-tags"])
        let wasMarked = guardState.merge(.current(PageInstructionScan(assessment: hidden, isWhole: true)), for: originalDoc)
        #expect(wasMarked)
        guardState.observe(ObservationUpdate(snapshot: other, generation: 2))
        let otherDoc = try #require(guardState.needsFullReading)
        #expect(guardState.markedFront == nil)
        _ = guardState.merge(.current(PageInstructionScan(assessment: .none, isWhole: true)), for: otherDoc)
        guardState.observe(ObservationUpdate(snapshot: original, generation: 3))
        #expect(guardState.markedFront == nil) // Never automatically mark from the title or fingerprint.
        #expect(guardState.needsFullReading == originalDoc)
        // The current real whole-page result, not a document identifier, reapplies the protection.
        let reapplied = guardState.merge(.current(PageInstructionScan(assessment: hidden, isWhole: true)), for: originalDoc)
        #expect(reapplied)
        guardState.observe(ObservationUpdate(snapshot: other, generation: 4))
        #expect(guardState.markedFront == nil)
        #expect(guardState.needsFullReading == nil) // The unrelated verified non-marked page remains cached.
    }

}
