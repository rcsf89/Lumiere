import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesRuntime

/// Native windows are synthetic; no screen capture, network or provider is involved in these fixtures.
@Suite("Window identity stays attached to the exact image")
struct VerifiedWindowPictureTests {
    private static let app = AppRef(name: "App", pid: 7)
    private static let rect = Rect(x: 0, y: 0, width: 10, height: 10)
    private static let window = WindowCaptureIdentity(pid: 7, token: 72, frame: rect)
    private static let secondWindow = WindowCaptureIdentity(pid: 7, token: 73, frame: rect)
    private static let otherAppWindow = WindowCaptureIdentity(pid: 8, token: 72, frame: rect)
    private static let proof = VerifiedWindowCapture(window: window, generation: 1)
    private static let picture = ImagePayload(data: Data("fixture".utf8), mimeType: "image/png", pixelWidth: 10, pixelHeight: 10)

    private static func tree(_ identity: WindowCaptureIdentity?) -> AccessibilitySnapshot {
        var snapshot = AccessibilitySnapshot(app: app, elements: [], capturedAt: Date())
        snapshot.windowCaptureIdentity = identity
        return snapshot
    }

    private static func frame(_ capture: VerifiedWindowCapture?, rect: Rect = VerifiedWindowPictureTests.rect) -> ScreenFrame {
        var frame = ScreenFrame(id: 1, display: DisplayID(rawValue: 1), capturedAt: Date(), frameInPoints: rect,
                                scale: 1, image: picture)
        frame.verifiedWindowCapture = capture
        return frame
    }

    private static func observer(tree: AccessibilitySnapshot, source: VerifiedFixtureSource) -> ScreenObserver {
        ScreenObserver(accessibilityReader: VerifiedFixtureReader(tree: tree), screenSource: source,
                       configuration: .init(snapshotReuseWindow: .seconds(5), ownProcessID: 1,
                                            frontmostLookupTimeout: .seconds(5), pageScanQuery: nil))
    }

    @Test func exactWindowRetainsTheImageUntilLiveProofIsRevoked() async throws {
        let source = VerifiedFixtureSource(Self.frame(Self.proof), live: Self.proof)
        let observer = Self.observer(tree: Self.tree(Self.window), source: source)
        let update = try await observer.currentObservation()
        #expect(update.image == Self.picture)
        #expect(update.verifiedWindowCapture == Self.proof)
        #expect(await observer.mayStillSendPicture(of: update))
        // Same pid, same title/geometry, different HWND.
        source.updateLive(VerifiedWindowCapture(window: Self.secondWindow, generation: 1))
        #expect(!(await observer.mayStillSendPicture(of: update)))
        let cached = try await observer.currentObservation()
        #expect(cached.image == nil)
        #expect(cached.imageFrameInPoints == nil)
        #expect(cached.verifiedWindowCapture == nil)
        // The same window is back, but its previous session was revoked.
        source.updateLive(VerifiedWindowCapture(window: Self.window, generation: 2))
        #expect(!(await observer.mayStillSendPicture(of: update)))
        source.updateLive(nil)
        #expect(!(await observer.mayStillSendPicture(of: update)))
        await observer.stop()
    }

    @Test func foregroundReportedAfterCaptureCannotRelabelPixels() async throws {
        // Every foreground lookup reports the tree's App, regardless of the capture's real window.
        for captured in [Self.otherAppWindow, Self.secondWindow] {
            let capture = VerifiedWindowCapture(window: captured, generation: 1)
            let source = VerifiedFixtureSource(Self.frame(capture), live: capture)
            let observer = Self.observer(tree: Self.tree(Self.window), source: source)
            let update = try await observer.currentObservation()
            #expect(update.snapshot.app == Self.app)
            #expect(update.image == nil)
            #expect(update.imageFrameInPoints == nil)
            #expect(update.verifiedWindowCapture == nil)
            await observer.stop()
        }
    }

    @Test func missingProofAndMismatchedGeometryAreNotTrusted() async throws {
        let cases: [(ScreenFrame, WindowCaptureIdentity?)] = [
            (Self.frame(nil), Self.window),
            (Self.frame(Self.proof), nil),
            (Self.frame(Self.proof, rect: Rect(x: 5, y: 5, width: 10, height: 10)), Self.window)
        ]
        for (frame, identity) in cases {
            let source = VerifiedFixtureSource(frame, live: Self.proof)
            let observer = Self.observer(tree: Self.tree(identity), source: source)
            #expect(try await observer.currentObservation().image == nil)
            // Even an externally supplied image update cannot skip the final proof check.
            let unbound = ObservationUpdate(snapshot: Self.tree(identity), image: Self.picture,
                                            imageFrameInPoints: frame.frameInPoints,
                                            verifiedWindowCapture: frame.verifiedWindowCapture)
            #expect(!(await observer.mayStillSendPicture(of: unbound)))
            await observer.stop()
        }
    }

    @Test func stoppedObserverDoesNotReturnItsRetainedSnapshotOrPicture() async throws {
        let source = VerifiedFixtureSource(Self.frame(Self.proof), live: Self.proof)
        var snapshot = Self.tree(Self.window)
        let hit = ScreenElement(id: ElementID(rawValue: "private"), role: .button, rawRole: "AXButton",
                                title: "fixture-private", frame: Self.rect, app: Self.app)
        snapshot.elements = [hit]
        let observer = Self.observer(tree: snapshot, source: source)
        let update = try await observer.currentObservation()
        #expect(update.image != nil)
        #expect(await observer.hitTest(Point(x: 2, y: 2)) != nil)
        await observer.stop()
        #expect(await observer.hitTest(Point(x: 2, y: 2)) == nil)
        #expect(!(await observer.mayStillSendPicture(of: update)))
        do {
            _ = try await observer.currentObservation()
            Issue.record("A stopped observer returned old context")
        } catch { }
    }

    @Test func serialisedEvidenceCannotReviveAWindowOrConsent() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        #expect(try decoder.decode(ScreenFrame.self, from: encoder.encode(Self.frame(Self.proof))).verifiedWindowCapture == nil)
        #expect(try decoder.decode(AccessibilitySnapshot.self, from: encoder.encode(Self.tree(Self.window))).windowCaptureIdentity == nil)
    }
}

private struct VerifiedFixtureReader: AccessibilityReader {
    let tree: AccessibilitySnapshot
    func frontmostApplication() async throws -> AppRef? { tree.app }
    func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot { tree }
    func element(at point: Point) async throws -> ScreenElement? { nil }
    func perform(_ actionName: String, on element: ElementID) async throws {}
    func setValue(_ value: String, on element: ElementID) async throws {}
    func focus(_ element: ElementID) async throws {}
    func changes(for app: AppRef?) -> AsyncStream<AccessibilityChange> { AsyncStream { $0.finish() } }
}

private final class VerifiedFixtureSource: ScreenSource, @unchecked Sendable {
    private let lock = NSLock()
    private let frame: ScreenFrame
    private var live: VerifiedWindowCapture?
    var requiresVerifiedWindowCapture: Bool { true }

    init(_ frame: ScreenFrame, live: VerifiedWindowCapture?) {
        self.frame = frame
        self.live = live
    }
    func updateLive(_ live: VerifiedWindowCapture?) { lock.withLock { self.live = live } }
    func maySendVerifiedWindowCapture(_ capture: VerifiedWindowCapture) -> Bool { lock.withLock { live == capture } }
    func displays() async throws -> [DisplayInfo] { [] }
    func capture(_ config: CaptureConfiguration) async throws -> ScreenFrame { frame }
    func frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func setActivity(_ level: CaptureActivity) async {}
}
