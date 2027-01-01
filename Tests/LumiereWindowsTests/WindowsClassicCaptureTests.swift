import Foundation
import Testing
import LumiereCore
import LumiereRuntime
@testable import LumiereWindows

/// Synthetic observations only; never reads the desktop or calls a provider.
@Suite("Classic CLI verified window coverage")
struct WindowsClassicCaptureTests {
    private let app = AppRef(name: "Fixture", pid: 7)
    private let agent = AgentProcessIdentity(pids: [6])
    private let vault = AppRef(bundleID: "com.1password.1password", name: "1Password", pid: 8)
    private let window = WindowsWindowObservation(pid: 7, token: 95, frame: Rect(x: -10, y: 0, width: 100, height: 100))
    private let root = ScreenElement(id: ElementID(rawValue: "root"), role: .window, rawRole: "Window")

    private func tree(_ elements: [ScreenElement]) -> AccessibilitySnapshot {
        var result = AccessibilitySnapshot(app: app, elements: elements, capturedAt: Date())
        result.windowCaptureIdentity = window.captureIdentity
        result.nativePrivacyMaskBounds = Dictionary(uniqueKeysWithValues: elements.compactMap { element in
            element.frame.map { (element.id, $0) }
        })
        return result
    }

    private func frame() -> ScreenFrame {
        var result = ScreenFrame(id: 1, display: DisplayID(rawValue: 1), capturedAt: Date(),
            frameInPoints: window.frame, scale: 1,
            image: ImagePayload(data: Data("synthetic".utf8), mimeType: "image/png", pixelWidth: 100, pixelHeight: 100))
        result.verifiedWindowCapture = VerifiedWindowCapture(window: window.captureIdentity, generation: 1)
        return result
    }

    @Test func unscopedRunStillRequiresOneEligibleForegroundApp() throws {
        try WindowsClassicCapture.requireTarget(app, expectedPID: nil, agent: agent)
        try WindowsClassicCapture.requireTarget(app, expectedPID: app.pid, agent: agent)
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.requireTarget(nil, expectedPID: nil, agent: agent)
        }
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.requireTarget(app, expectedPID: 20, agent: agent)
        }
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.requireTarget(AppRef(name: "Own", pid: 6), expectedPID: nil, agent: agent)
        }
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.requireTarget(vault, expectedPID: nil, agent: agent)
        }
    }

    @Test func emptyIncompleteAndUnboundCoverageRefuseTheWholeObservation() throws {
        let eligible = tree([root])
        #expect(try WindowsClassicCapture.verifiedCoverage(eligible, window: window, agent: agent).isEmpty)
        var cases = [tree([])]
        var other = eligible
        other.truncated = true; cases.append(other)
        other = eligible; other.offscreenLeftOut = true; cases.append(other)
        other = eligible; other.elements[0].depth = 12; cases.append(other)
        other = eligible; other.windowCaptureIdentity = nil; cases.append(other)
        other = eligible; other.windowCaptureIdentity = .init(pid: 7, token: 96, frame: window.frame); cases.append(other)
        other = eligible; other.elements[0].app = vault; cases.append(other)
        other = eligible; other.elements[0].app = AppRef(name: "Agent", pid: 6); cases.append(other)
        for incomplete in cases {
            #expect(throws: LumiereError.self) {
                try WindowsClassicCapture.verifiedCoverage(incomplete, window: window, agent: agent)
            }
        }
    }

    @Test func secureLabelAndNativePasswordEvidenceRequireMasks() throws {
        var field = ScreenElement(id: ElementID(rawValue: "password"), role: .textField, rawRole: "AXTextField",
                                  title: "Password", value: "private-fixture")
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.verifiedCoverage(tree([root, field]), window: window, agent: agent)
        }
        field.frame = Rect(x: 0, y: 0, width: 3, height: 8)
        let before = try WindowsClassicCapture.verifiedCoverage(tree([root, field]), window: window, agent: agent)
        #expect(before == [field.frame!])
        field.frame = Rect(x: 1, y: 1, width: 3, height: 8)
        let after = try WindowsClassicCapture.verifiedCoverage(tree([root, field]), window: window, agent: agent)
        #expect(throws: LumiereError.self) { try WindowsCaptureGate.requireMatchingMasks(before, after) }
    }

    @Test func pixelsAndTreeMustProveSameWindowAndGeneration() throws {
        let windowTree = tree([root])
        let image = frame()
        try WindowsClassicCapture.requirePair(frame: image, snapshot: windowTree, window: window, generation: 1)
        var wrong = windowTree
        wrong.windowCaptureIdentity = .init(pid: window.pid, token: 96, frame: window.frame)
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.requirePair(frame: image, snapshot: wrong, window: window, generation: 1)
        }
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.requirePair(frame: image, snapshot: windowTree, window: window, generation: 2)
        }
        var mismatched = image
        mismatched.frameInPoints = Rect(x: -9, y: 0, width: 100, height: 100)
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.requirePair(frame: mismatched, snapshot: windowTree, window: window, generation: 1)
        }
        mismatched = image; mismatched.verifiedWindowCapture = nil
        #expect(throws: LumiereError.self) {
            try WindowsClassicCapture.requirePair(frame: mismatched, snapshot: windowTree, window: window, generation: 1)
        }
    }

    @Test func promptContainsOnlyEligibleRedactedLabelsNotPrivateEvidence() {
        let rawKey = "fixture-secret-marker-do-not-send"
        let secure = ScreenElement(id: ElementID(rawValue: "field"), role: .textField, rawRole: "Edit",
            subrole: "AXSecureTextField", title: "private-title", value: "private-value", help: "private-help")
        let own = ScreenElement(id: ElementID(rawValue: "own"), role: .group, rawRole: "Group", title: "agent-private",
            app: AppRef(name: "Agent", pid: 6))
        let child = ScreenElement(id: ElementID(rawValue: "child"), role: .button, rawRole: "Button",
                                  title: "descendant-private", parent: own.id)
        let other = ScreenElement(id: ElementID(rawValue: "vault"), role: .group, rawRole: "Group",
                                  title: "vault-private", app: vault)
        let okay = ScreenElement(id: ElementID(rawValue: "public-button"), role: .button, rawRole: "Button",
                                 title: "Visible \(rawKey)", value: "ordinary-value-not-exported")
        let redactor = PrivacyRedactor(knownSecrets: [Secret(rawKey)])
        let text = WindowsClassicCapture.elementDirectory(tree([secure, own, child, other, okay]),
                                                           agent: agent, redactor: redactor)
        #expect(text.contains("[SECURE FIELD]"))
        #expect(text.contains("Visible"))
        for privateText in ["private-title", "private-value", "private-help", "agent-private", "descendant-private",
                            "vault-private", "ordinary-value-not-exported", rawKey] {
            #expect(!text.contains(privateText))
        }
        // The same redactor covers the explicitly selected credential even if a prior model step echoes it.
        #expect(!redactor.redactText("Previous steps: type \"\(rawKey)\"").text.contains(rawKey))
    }
}
