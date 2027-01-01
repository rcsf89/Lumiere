import Foundation
import Testing
import LumiereCore
@testable import LumiereWindows

/// Synthetic privacy evidence; no Windows desktop, subprocess or provider is touched.
@Suite("Windows GUI verified redaction")
struct WindowsCaptureGateTests {
    private let app = AppRef(name: "Fixture", pid: 7)
    private let obs = WindowsWindowObservation(pid: 7, token: 9, frame: Rect(x: 0, y: 0, width: 100, height: 100))
    private let plain = ScreenElement(id: ElementID(rawValue: "root"), role: .window, rawRole: "Window")

    @Test func protectedAgentRequiresOneIdentifiableWindowBeforeCallingNativeReader() throws {
        #expect(throws: LumiereError.self) { try WindowsAccessibilityReader.requireSnapshotWindow(nil, scoped: true) }
        #expect(throws: LumiereError.self) {
            try WindowsAccessibilityReader.requireSnapshotWindow(
                WindowCaptureIdentity(pid: 0, token: 9, frame: obs.frame), scoped: true)
        }
        try WindowsAccessibilityReader.requireSnapshotWindow(obs.captureIdentity, scoped: true)
        // The explicitly separate native/CLI diagnostic reader retains its former interface.
        try WindowsAccessibilityReader.requireSnapshotWindow(nil, scoped: false)
    }

    @Test func noTicketBeforeStartDuringStopOrAfterReopen() throws {
        let gate = WindowsCaptureGate()
        #expect(throws: LumiereError.self) { try gate.ticket() }
        gate.open(3)
        let lateRender = try gate.ticket()
        gate.invalidate()
        #expect(throws: LumiereError.self) { try gate.check(lateRender) }
        gate.open(4)
        #expect(throws: LumiereError.self) { try gate.check(lateRender) }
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

    @Test func suspendResumeRetiresOldTicketsForTheSameGeneration() throws {
        let gate = WindowsCaptureGate()
        gate.open(3)
        let before = try gate.ticket()
        try gate.check(before)
        gate.suspend()
        #expect(throws: LumiereError.self) { try gate.ticket() }
        #expect(throws: LumiereError.self) { try gate.check(before) }
        gate.resume()
        let after = try gate.ticket()
        #expect(after != before)
        try gate.check(after)
        #expect(throws: LumiereError.self) { try gate.check(before) }
        // Every suspend retires the then-current ticket, not just the first.
        gate.suspend()
        #expect(throws: LumiereError.self) { try gate.check(after) }
        gate.resume()
        let fresh = try gate.ticket()
        #expect(fresh != after)
        #expect(fresh != before)
        try gate.check(fresh)
    }

    @Test func openingWhileSuspendedIssuesNothingUntilResume() throws {
        let gate = WindowsCaptureGate()
        gate.suspend()
        gate.open(3)
        #expect(throws: LumiereError.self) { try gate.ticket() }
        gate.resume()
        let ticket = try gate.ticket()
        #expect(ticket != 3)
        try gate.check(ticket)
        #expect(throws: LumiereError.self) { try gate.check(3) }
        // Resuming never reopens a generation invalidated while suspended.
        gate.suspend()
        gate.invalidate()
        gate.resume()
        #expect(throws: LumiereError.self) { try gate.ticket() }
        #expect(throws: LumiereError.self) { try gate.check(ticket) }
    }

    @Test func aSuspendResumeWhileRenderingDoesNotYieldTheOldPixels() async throws {
        let gate = WindowsCaptureGate()
        gate.open(3)
        let ticket = try gate.ticket()
        var reads = 0
        do {
            _ = try await gate.verifiedFrame(ticket, readMasks: { reads += 1; return [] }, render: { _ in
                gate.suspend()
                gate.resume()
                return "synthetic-pixels"
            }, verifyScope: {})
            Issue.record("A pre-suspend frame was returned after resume")
        } catch { #expect(reads == 1) }
    }

    @Test func missingIncompleteOrMisboundTreeDoesNotMeanNoSensitiveFields() throws {
        let tree = AccessibilitySnapshot(app: app, elements: [plain], capturedAt: Date())
        #expect(try WindowsCaptureGate.masks(for: tree, covering: obs).isEmpty)
        var wrong = tree
        wrong.app = AppRef(name: "Other", pid: 8)
        #expect(throws: LumiereError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
        wrong = tree; wrong.truncated = true
        #expect(throws: LumiereError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
        wrong = tree; wrong.elements = []
        #expect(throws: LumiereError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
        wrong = tree; wrong.offscreenLeftOut = true
        #expect(throws: LumiereError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
        wrong = tree; wrong.elements[0].depth = 12
        #expect(throws: LumiereError.self) { try WindowsCaptureGate.masks(for: wrong, covering: obs) }
    }

    @Test func embeddedOwnOrPasswordManagerSurfaceRefusesWholeWindow() throws {
        var element = plain
        element.id = ElementID(rawValue: "embedded")
        for privateApp in [AppRef(name: "Lumiere", pid: 99), AppRef(bundleID: "com.1password.1password", name: "1Password", pid: 98)] {
            element.app = privateApp
            let tree = AccessibilitySnapshot(app: app, elements: [plain, element], capturedAt: Date())
            #expect(throws: LumiereError.self) { try WindowsCaptureGate.masks(for: tree, covering: obs, ownProcessIDs: [99]) }
        }
    }

    @Test func missingAndChangedPasswordGeometryDropTheEntirePicture() throws {
        var field = ScreenElement(id: ElementID(rawValue: "password"), role: .textField,
                                  rawRole: "Edit", subrole: "AXSecureTextField")
        func boxes(_ field: ScreenElement) throws -> Set<Rect> {
            var tree = AccessibilitySnapshot(app: app, elements: [plain, field], capturedAt: Date())
            tree.nativePrivacyMaskBounds = field.frame.map { [field.id: $0] } ?? [:]
            return try WindowsCaptureGate.masks(for: tree, covering: obs)
        }
        #expect(throws: LumiereError.self) { try boxes(field) }
        field.frame = Rect(x: 150, y: 0, width: 4, height: 4)
        #expect(throws: LumiereError.self) { try boxes(field) }
        field.frame = Rect(x: -1, y: 0, width: 4, height: 4)
        // The narrow action rect alone is never independent mask evidence.
        #expect(throws: LumiereError.self) {
            try WindowsCaptureGate.masks(for: AccessibilitySnapshot(app: app, elements: [plain, field], capturedAt: Date()), covering: obs)
        }
        let before = try boxes(field)
        #expect(before == [Rect(x: 0, y: 0, width: 3, height: 4)])
        field.frame = Rect(x: 10, y: 10, width: 4, height: 4)
        #expect(throws: LumiereError.self) { try WindowsCaptureGate.requireMatchingMasks(before, boxes(field)) }
        try WindowsCaptureGate.requireMatchingMasks(before, before)
    }
    @Test func changedWindowOrUnrepresentableSecureGeometryCannotYieldMaskedFrame() throws {
        let field = ScreenElement(id: ElementID(rawValue: "password"), role: .textField,
            rawRole: "Edit", subrole: "AXSecureTextField", frame: .init(x: -5.25,y: -3.75,width: 4.75,height: 3.125))
        var tree = AccessibilitySnapshot(app: app, elements: [plain, field], capturedAt: Date())
        tree.nativePrivacyMaskBounds = field.frame.map { [field.id: $0] } ?? [:]
        let negative = WindowsWindowObservation(pid: app.pid, token: 9,
            frame: Rect(x: -5,y: -4,width: 10,height: 8))
        let mask = try WindowsCaptureGate.masks(for: tree, covering: negative)
        #expect(mask.count == 1)
        let fractional = WindowsWindowObservation(pid: app.pid, token: 9,
            frame: Rect(x: -5.1,y: -4,width: 10,height: 8))
        #expect(throws: LumiereError.self) { try WindowsCaptureGate.masks(for: tree, covering: fractional) }
        let resized = WindowsWindowObservation(pid: app.pid, token: 9,
            frame: Rect(x: -4,y: -4,width: 9,height: 8))
        #expect(throws: LumiereError.self) {
            let changed = try WindowsCaptureGate.masks(for: tree, covering: resized)
            try WindowsCaptureGate.requireMatchingMasks(mask, changed)
        }
    }

}
