import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Known folder execution receipts")
struct KnownFolderReceiptTests {
    private static let app = AppRef(bundleID: nil, name: "explorer", pid: 13)
    private static let window = WindowCaptureIdentity(pid: 13, token: 12, frame: Rect(x: 0, y: 0, width: 100, height: 100))

    private actor Controller: KnownFolderApplicationController {
        let receipt: KnownFolderOpenResult
        var opened = 0
        var generic = 0
        init(_ receipt: KnownFolderOpenResult) { self.receipt = receipt }
        func open(knownFolder: KnownSystemFolder) async -> KnownFolderOpenResult { opened += 1; return receipt }
        func open(application: String) async throws -> AppRef { generic += 1; return KnownFolderReceiptTests.app }
        func open(url: URL) async throws {}
        func activate(_ app: AppRef) async throws {}
        func runningApplications() async throws -> [AppRef] { [KnownFolderReceiptTests.app] }
    }

    @Test(arguments: [KnownFolderOpenResult.alreadyOpen, .confirmed(application: KnownFolderReceiptTests.app, window: KnownFolderReceiptTests.window), .notSent, .unsupported, .unconfirmed])
    func oneTypedRoute(_ receipt: KnownFolderOpenResult) async {
        let controller = Controller(receipt)
        let page = AccessibilitySnapshot(app: Self.app, windowTitle: "Fixture", elements: [], capturedAt: .now)
        let reader = FakeAccessibilityReader(snapshots: [page], frontmost: page.app)
        let input = FakeInputDriver()
        let executor = ActionExecutor(input: input, applications: controller,
            accessibility: reader, clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        var step = ActionStep(id: UUID(), action: .openApplication(name: KnownSystemFolder.downloads.rawValue), origin: .fastPath)
        step.locallyAskedSystemFolder = .downloads
        let result = await executor.executeStep(step)
        #expect(await controller.opened == 1)
        #expect(await controller.generic == 0)
        #expect(input.recordedPrimitives().isEmpty)
        let confirmed = if case .confirmed = receipt { true } else { false }
        let already = receipt == .alreadyOpen
        #expect(result.knownFolderReceipt == receipt)
        #expect((result.outcome == .success) == (confirmed || already))
        #expect(result.goalAlreadySatisfied == already)
        #expect(result.journalEffect == (confirmed ? Optional(true) : receipt == .unconfirmed ? nil : Optional(false)))
        #expect(result.interruptSource == ((confirmed || already) ? nil : .safety))
    }

    @Test(arguments: [ActionOrigin.planner, .fastPath, .untrusted, .user])
    func noOriginFlagGrantsFolderRoute(_ origin: ActionOrigin) async {
        let controller = Controller(.confirmed(application: Self.app, window: Self.window))
        let page = AccessibilitySnapshot(app: Self.app, windowTitle: "Fixture", elements: [], capturedAt: .now)
        let executor = ActionExecutor(input: FakeInputDriver(), applications: controller,
            accessibility: FakeAccessibilityReader(snapshots: [page], frontmost: page.app),
            clock: RecordingClock(), style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        var step = ActionStep(id: UUID(), action: .openApplication(name: KnownSystemFolder.downloads.rawValue), origin: origin)
        if origin != .fastPath { step.locallyAskedSystemFolder = .downloads } // even a hand-forged marker is insufficient
        let result = await executor.executeStep(step)
        #expect(await controller.opened == 0)
        #expect(await controller.generic == 0)
        #expect(result.knownFolderReceipt == .notSent)
        #expect(result.journalEffect == false)
        #expect(result.interruptSource == .safety)
    }
}
