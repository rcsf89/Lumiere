import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereWindows

@Suite("Classic Windows CLI: final input boundary")
struct WindowsRunInputFenceTests {
    private let frame = Rect(x: -200, y: 30, width: 640, height: 480)

    @Test("Missing, replaced, moved or covered foreground targets refuse input even within one process")
    func focusIdentity() throws {
        let target = WindowsWindowObservation(pid: 31, token: 6, frame: frame)
        try WindowsRunInputFence.check(stopped: false, observed: target, foreground: target, requiredPID: 31)
        let changed: [WindowsWindowObservation?] = [
            nil, WindowsWindowObservation(pid: 31, token: 7, frame: frame),
            WindowsWindowObservation(pid: 32, token: 6, frame: frame),
            WindowsWindowObservation(pid: 31, token: 6, frame: Rect(x: -201, y: 30, width: 640, height: 480))
        ]
        for other in changed {
            #expect(throws: WindowsRunRefusal.targetChanged) {
                try WindowsRunInputFence.check(stopped: false, observed: target, foreground: other, requiredPID: 31)
            }
        }
        #expect(throws: WindowsRunRefusal.targetChanged) {
            try WindowsRunInputFence.check(stopped: false, observed: target, foreground: target, requiredPID: 31, covered: true)
        }
    }

    @Test("Emergency stop wins regardless of available focus evidence")
    func stopWins() {
        #expect(throws: WindowsRunRefusal.stopped) {
            try WindowsRunInputFence.check(stopped: true, observed: nil, foreground: nil, requiredPID: nil)
        }
    }

    @Test("Scoped runs cannot leave their selected app by launch, URL or activation")
    func scopeExit() throws {
        let url = try #require(URL(string: "https://example.invalid/"))
        let app = AppRef(bundleID: nil, name: "Synthetic", pid: 31)
        for action: Action in [.openApplication(name: "Synthetic"), .openURL(url), .activate(app)] {
            #expect(throws: WindowsRunRefusal.scopeChange) { try WindowsRunInputFence.checkTransition(scoped: true, action: action) }
            try WindowsRunInputFence.checkTransition(scoped: false, action: action)
        }
        try WindowsRunInputFence.checkTransition(scoped: true, action: .wait(milliseconds: 1))
    }

    @Test("Stay in the same known non-secure control for typing and shortcuts")
    func watchedField() throws {
        let a = ElementID(rawValue: "A"), b = ElementID(rawValue: "B")
        try WindowsRunInputFence.checkField(approved: a, current: a, secure: false, enabled: true)
        let changes: [(ElementID?, ElementID?, Bool, Bool)] = [
            (a, b, false, true), (a, nil, false, true), (nil, nil, false, true),
            (a, a, true, true), (a, a, false, false)
        ]
        for (approved, current, secure, enabled) in changes {
            #expect(throws: WindowsRunRefusal.focusChanged) {
                try WindowsRunInputFence.checkField(approved: approved, current: current, secure: secure, enabled: enabled)
            }
        }
    }

    @Test("A throwing verify boundary refuses execute and executeChecked before any native operation")
    func verifyBoundaryRefuses() async {
        let driver = WindowsInputDriver(verifyBoundary: { throw CancellationError() })
        #expect(throws: CancellationError.self) {
            try driver.executeChecked(.typeText("test")) {}
        }
        await #expect(throws: CancellationError.self) {
            try await driver.execute(.typeText("test"))
        }
        // A passing boundary still composes with the caller's own verify.
        let open = WindowsInputDriver()
        #expect(throws: WindowsRunRefusal.stopped) {
            try open.executeChecked(.typeText("test")) { throw WindowsRunRefusal.stopped }
        }
    }

    @Test("An already-stopped driver refuses before issuing any native operation")
    func noNativeInputOnStop() {
        let p = Point(x: 0, y: 0)
        let fake: [InputPrimitive] = [.click(button: .left, at: p, count: 2), .moveMouse(to: p), .typeText("test")]
        for item in fake {
            #expect(throws: WindowsRunRefusal.stopped) {
                try WindowsInputDriver.executeSync(item, verify: { throw WindowsRunRefusal.stopped })
            }
        }
    }
}
