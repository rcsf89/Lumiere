import Foundation
import Testing
import VersaillesCore
@testable import VersaillesWindows

/// Synthetic privacy evidence; no Windows desktop, subprocess or provider is touched.
@Suite("Windows GUI verified redaction")
struct WindowsCaptureGateTests {
    private let app = AppRef(name: "Fixture", pid: 7)
    private let obs = WindowsWindowObservation(pid: 7, token: 9, frame: Rect(x: 0, y: 0, width: 100, height: 100))
    private let plain = ScreenElement(id: ElementID(rawValue: "root"), role: .window, rawRole: "Window")

    @Test func protectedAgentRequiresOneIdentifiableWindowBeforeCallingNativeReader() throws {
        #expect(throws: VersaillesError.self) { try WindowsAccessibilityReader.requireSnapshotWindow(nil, scoped: true) }
        #expect(throws: VersaillesError.self) {
            try WindowsAccessibilityReader.requireSnapshotWindow(
                WindowCaptureIdentity(pid: 0, token: 9, frame: obs.frame), scoped: true)
        }
        try WindowsAccessibilityReader.requireSnapshotWindow(obs.captureIdentity, scoped: true)
        // The explicitly separate native/CLI diagnostic reader retains its former interface.
        try WindowsAccessibilityReader.requireSnapshotWindow(nil, scoped: false)
    }

    @Test func noTicketBeforeStartDuringStopOrAfterReopen() throws {
        let gate = WindowsCaptureGate()
        #expect(throws: VersaillesError.self) { try gate.ticket() }
        gate.open(3)
        let lateRender = try gate.ticket()
        gate.invalidate()
        #expect(throws: VersaillesError.self) { try gate.check(lateRender) }
        gate.open(4)
        #expect(throws: VersaillesError.self) { try gate.check(lateRender) }
        try gate.check(try gate.ticket())
    }

    @Test func aReopenWhileRenderingDoesNotYieldTheOldPixels() async throws {
        let gate = WindowsCaptureGate()
        gate.open(3)
        var reads = 0
        do {
            _ = try await gate.verifiedFrame(3, readMasks: { reads += 1; return [] }, render: { _ in
                gate.invalidate()
                gate.open(4)
                return "synthetic-pixels"
            }, verifyScope: {})
            Issue.record("A revoked frame was returned")
        } catch { #expect(reads == 1) }
    }

    @Test func aMissingFirstReadingPreventsRendering() async {
        let gate = WindowsCaptureGate()
        gate.open(9)
        var rendered = false
        do {
            _ = try await gate.verifiedFrame(9, readMasks: { throw WindowsCaptureGate.unavailable },
                render: { _ in rendered = true; return 1 }, verifyScope: {})
            Issue.record("Missing redaction evidence yielded a picture")
        } catch { #expect(!rendered) }
    }

    @Test func missingIncompleteOrMisboundTreeDoesNotMeanNoSensitiveFields() throws {
        let tree = AccessibilitySnapshot(app: app, elements: [plain], capturedAt: Date())
        #expect(try WindowsCaptureGate.masks(for: tree, covering: obs).isEmpty)
        var wrong = tree
        wrong.app = AppRef(name: "Other", pid: 8)
        #expect(throws: VersaillesError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
        wrong = tree; wrong.truncated = true
        #expect(throws: VersaillesError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
        wrong = tree; wrong.elements = []
        #expect(throws: VersaillesError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
        wrong = tree; wrong.offscreenLeftOut = true
        #expect(throws: VersaillesError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
        wrong = tree; wrong.elements[0].depth = 12
        #expect(throws: VersaillesError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
    }

    @Test func missingAndChangedPasswordGeometryDropTheEntirePicture() throws {
        var field = ScreenElement(id: ElementID(rawValue: "password"), role: .textField,
                                  rawRole: "Edit", subrole: "AXSecureTextField")
        func boxes(_ field: ScreenElement) throws -> Set<Rect> {
            try WindowsCaptureGate.masks(for: AccessibilitySnapshot(app: app, elements: [plain, field], capturedAt: Date()), covering: obs)
        }
        #expect(throws: VersaillesError.self) { try boxes(field) }
        field.frame = Rect(x: 150, y: 0, width: 4, height: 4)
        #expect(throws: VersaillesError.self) { try boxes(field) }
        field.frame = Rect(x: -1, y: 0, width: 4, height: 4)
        let before = try boxes(field)
        #expect(before == [Rect(x: 0, y: 0, width: 3, height: 4)])
        field.frame = Rect(x: 10, y: 10, width: 4, height: 4)
        #expect(throws: VersaillesError.self) { try WindowsCaptureGate.requireMatchingMasks(before, boxes(field)) }
        try WindowsCaptureGate.requireMatchingMasks(before, before)
    }
}
