import Foundation
import Testing
import LumiereCore
@testable import LumiereWindows

/// Synthetic coverage facts. No host window, provider, clipboard, pixels, input or network access.
@Suite("Whole-page Windows text scan coverage")
struct WindowsPageInstructionCoverageTests {
    @Test func aDepthLimitDoesNotProveACompletePage() {
        let app = AppRef(name: "Fixture", pid: 89)
        let id = WindowCaptureIdentity(pid: 89, token: 77, frame: Rect(x: -10, y: 0, width: 600, height: 300))
        for (depth, omitted, truncated, expectedIncomplete) in [(0, false, false, false), (11, false, false, false),
                                                                 (12, false, false, true), (13, false, false, true),
                                                                 (2, true, false, true), (2, false, true, true)] {
            let item = ScreenElement(id: .init(rawValue: "v"), role: .staticText, rawRole: "AXStaticText",
                                     value: "Ordinary fixture", depth: depth, app: app)
            var source = AccessibilitySnapshot(app: app, windowTitle: "Fixture", elements: [item],
                                              capturedAt: .distantPast, truncated: truncated, pageFingerprint: 5)
            source.windowCaptureIdentity = id
            source.offscreenLeftOut = omitted
            let part = WindowsAccessibilityReader.instructionPart(source, requestedDepth: 12)
            #expect(part.truncated == expectedIncomplete)
            #expect(part.elements == source.elements)
            #expect(part.windowCaptureIdentity == id && part.pageFingerprint == 5)
            #expect(source.truncated == truncated)
        }
        let empty = AccessibilitySnapshot(app: app, windowTitle: "Fixture", elements: [], capturedAt: .distantPast)
        #expect(WindowsAccessibilityReader.instructionPart(empty, requestedDepth: 12).truncated)
    }
}
