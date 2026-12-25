import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereWindows

@Suite("Windows wheel distances")
struct WindowsWheelDistanceTests {
    @Test(arguments: [(-400.0, -480), (400.0, 480), (-50.0, -60), (0.0, 0), (-1e9, -1_000_000), (1e9, 1_000_000)])
    func boundedDistances(_ points: Double, _ expected: Int) {
        let deltas = WindowsInputDriver.wheelDeltas(points)
        #expect(deltas.reduce(0) { $0 + Int($1) } == expected)
        #expect(deltas.allSatisfy { abs(Int($0)) <= 32_767 && $0 != 0 })
    }

    @Test func nonFinite() {
        #expect(WindowsInputDriver.wheelDeltas(.nan).isEmpty)
        #expect(WindowsInputDriver.wheelDeltas(.infinity).isEmpty)
        #expect(WindowsInputDriver.wheelDeltas(-.infinity).isEmpty)
    }

    @Test(arguments: [(Double.nan, 0.0), (0.0, Double.nan), (Double.infinity, 50.0),
                      (50.0, -Double.infinity)])
    func invalidAxisNeverReachesNativeDispatch(_ dx: Double, _ dy: Double) {
        let driver = WindowsInputDriver()
        var boundaryChecks = 0
        #expect(throws: LumiereError.invalidInput("Non-finite scroll distance")) {
            try driver.executeChecked(.scroll(at: Point(x: 0, y: 0), dx: dx, dy: dy)) {
                boundaryChecks += 1
                // The first check is the entry fence; any dispatch must hit this second check
                // before authorizing or moving the pointer. Thus even a missing distance guard
                // cannot send native input during this regression test.
                if boundaryChecks > 1 { throw CancellationError() }
            }
        }
        #expect(boundaryChecks == 1)
    }
}

@Suite("WindowsInputDriver.virtualKey")
struct WindowsVirtualKeyTests {
    @Test("letters map to VK_A...VK_Z")
    func letters() throws {
        #expect(try WindowsInputDriver.virtualKey(for: "a").0 == 0x41)
        #expect(try WindowsInputDriver.virtualKey(for: "z").0 == 0x5A)
        #expect(try WindowsInputDriver.virtualKey(for: "Z").0 == 0x5A)
    }

    @Test("digits map to VK_0...VK_9")
    func digits() throws {
        #expect(try WindowsInputDriver.virtualKey(for: "0").0 == 0x30)
        #expect(try WindowsInputDriver.virtualKey(for: "9").0 == 0x39)
    }

    @Test("function keys map to VK_F1...VK_F24")
    func functionKeys() throws {
        #expect(try WindowsInputDriver.virtualKey(for: "f1").0 == 0x70)
        #expect(try WindowsInputDriver.virtualKey(for: "f12").0 == 0x7B)
        #expect(try WindowsInputDriver.virtualKey(for: "f24").0 == 0x87)
    }

    @Test("named and navigation keys resolve with correct extended flags")
    func namedKeys() throws {
        #expect(try WindowsInputDriver.virtualKey(for: "return") == (0x0D, false))
        #expect(try WindowsInputDriver.virtualKey(for: "escape") == (0x1B, false))
        #expect(try WindowsInputDriver.virtualKey(for: "up") == (0x26, true))
        #expect(try WindowsInputDriver.virtualKey(for: "forward-delete") == (0x2E, true))
    }

    @Test("unknown keys throw invalidInput")
    func unknownKeys() {
        for key in ["f25", "unknown-key", "f0", ""] {
            do {
                _ = try WindowsInputDriver.virtualKey(for: key)
                Issue.record("expected invalidInput for '\(key)'")
            } catch let error as LumiereError {
                guard case .invalidInput = error else {
                    Issue.record("expected invalidInput, got \(error)")
                    continue
                }
            } catch {
                Issue.record("expected LumiereError, got \(error)")
            }
        }
    }

    @Test("agentTag is non-zero so injected input is identifiable")
    func agentTag() {
        #expect(WindowsInputDriver().agentTag != 0)
    }
}

@Suite("WindowsTextInsertionPolicy")
struct WindowsTextInsertionPolicyTests {
    @Test("secure fields are always refused")
    func secureField() {
        #expect(WindowsTextInsertionPolicy.refusal(appName: "Notepad", bundleID: nil, subrole: "AXSecureTextField") == .secureField)
    }

    @Test("terminal apps are unsuitable for UIA value writes")
    func terminals() {
        for name in ["powershell", "cmd", "WindowsTerminal", "pwsh"] {
            if case .unsuitable = WindowsTextInsertionPolicy.refusal(appName: name, bundleID: nil, subrole: nil) {
                continue
            }
            Issue.record("expected .unsuitable for '\(name)'")
        }
        if case .unsuitable = WindowsTextInsertionPolicy.refusal(
            appName: nil, bundleID: "C:\\Windows\\System32\\cmd.exe", subrole: nil
        ) {} else {
            Issue.record("expected .unsuitable for cmd.exe bundle id")
        }
    }

    @Test("ordinary apps are not refused")
    func ordinaryApps() {
        #expect(WindowsTextInsertionPolicy.refusal(appName: "notepad", bundleID: nil, subrole: nil) == nil)
        #expect(WindowsTextInsertionPolicy.refusal(appName: "chrome", bundleID: nil, subrole: nil) == nil)
        #expect(WindowsTextInsertionPolicy.refusal(appName: nil, bundleID: nil, subrole: nil) == nil)
    }
}
