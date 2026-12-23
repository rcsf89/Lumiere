import Foundation
import Testing
import VersaillesCore
@testable import VersaillesWindows

/// Synthetic cases only: no screen, UI automation, input or network required.
@Suite("Windows explicit capture scope")
struct WindowsCaptureScopeTests {
    private func monitor(_ id: UInt32, left: Int32, primary: Bool = false) -> DisplayMonitors {
        DisplayMonitors(id: DisplayID(rawValue: id), left: left, top: 0, width: 1920, height: 1080, isPrimary: primary)
    }

    @Test("An absent selection may default; a stale selection never does")
    func staleDisplay() throws {
        let main = monitor(41, left: 0, primary: true)
        let other = monitor(73, left: -1920)
        let oldTarget = other.id
        #expect(try WindowsScopeSelection.monitor(nil, in: [other, main]) == main)
        #expect(try WindowsScopeSelection.monitor(oldTarget, in: [other, main]) == other)
        #expect(try WindowsScopeSelection.monitor(oldTarget, in: [main, other]) == other)
        #expect(throws: VersaillesError.self) { try WindowsScopeSelection.monitor(oldTarget, in: [main]) }
        #expect(throws: VersaillesError.self) { try WindowsScopeSelection.monitor(oldTarget, in: [other, other]) }
        #expect(throws: VersaillesError.self) { try WindowsScopeSelection.monitor(DisplayID(rawValue: 0), in: [main]) }
        #expect(throws: VersaillesError.self) { try WindowsScopeSelection.monitor(nil, in: []) }
    }

    @Test("An agent cannot ask for monitor-scoped pixels and accidentally send another monitor's UIA text")
    func agentMonitorRefusal() throws {
        for id: UInt32 in [0, 1, 41, UInt32.max] {
            #expect(throws: VersaillesError.self) { try WindowsCaptureScope.validateAgentDisplay(DisplayID(rawValue: id)) }
        }
        try WindowsCaptureScope.validateAgentDisplay(nil)
        // The separate, pixel-only capture path may select its actual target.
        let shown = monitor(41, left: -1920)
        #expect(try WindowsScopeSelection.monitor(shown.id, in: [shown]) == shown)
    }

    @Test("A window's identity, position and size must match across UIA, redaction and capture")
    func observationGeometry() throws {
        let rect = Rect(x: -400, y: 80, width: 700, height: 500)
        let before = WindowsWindowObservation(pid: 20, token: 47, frame: rect)
        try before.requireSame(as: WindowsWindowObservation(pid: 20, token: 47, frame: rect))
        for changed in [
            WindowsWindowObservation(pid: 21, token: 47, frame: rect),
            WindowsWindowObservation(pid: 20, token: 91, frame: rect),
            WindowsWindowObservation(pid: 20, token: 47, frame: Rect(x: -399, y: 80, width: 700, height: 500)),
            WindowsWindowObservation(pid: 20, token: 47, frame: Rect(x: -400, y: 81, width: 700, height: 500)),
            WindowsWindowObservation(pid: 20, token: 47, frame: Rect(x: -400, y: 80, width: 701, height: 500)),
            WindowsWindowObservation(pid: 20, token: 47, frame: Rect(x: -400, y: 80, width: 700, height: 501)),
        ] {
            #expect(throws: VersaillesError.self) { try before.requireSame(as: changed) }
        }
    }

    @Test("Only a unique unchanged window can be bound or recaptured")
    func uniqueWindow() throws {
        let pinned = try WindowsScopeSelection.window([47], pinned: nil)
        #expect(try WindowsScopeSelection.window([47], pinned: pinned) == 47)
        #expect(throws: VersaillesError.self) { try WindowsScopeSelection.window([47, 91], pinned: nil) }
        #expect(throws: VersaillesError.self) { try WindowsScopeSelection.window([47, 91], pinned: pinned) }
        #expect(throws: VersaillesError.self) { try WindowsScopeSelection.window([], pinned: pinned) }
        #expect(throws: VersaillesError.self) { try WindowsScopeSelection.window([91], pinned: pinned) }
    }

    @Test("Missing, repeated or malformed options cannot quietly widen capture")
    func strictOptions() throws {
        #expect(try WindowsCaptureScope.positiveOption("--display", in: []) == nil)
        #expect(try WindowsCaptureScope.positiveOption("--display", in: ["--display", "41"]) == 41)
        for args in [["--display"], ["--display", ""], ["--display", "-1"], ["--display", "0"],
                     ["--display", "abc"], ["--display", "4294967296"], ["--display", "1", "--display", "2"],
                     ["--display=41"], ["--display", "--format", "png"]] {
            #expect(throws: VersaillesError.self) { try WindowsCaptureScope.positiveOption("--display", in: args) }
        }
        #expect(throws: VersaillesError.self) { try WindowsCaptureScope.positiveOption("--app-pid", in: ["--app-pid", "invalid"]) }
    }

    @Test("Screen pixels may have unequal horizontal/vertical resize factors and a negative desktop origin")
    func pixelMapping() {
        let rect = Rect(x: -1920, y: -100, width: 1920, height: 1080)
        let point = Point(x: 500, y: 281)
        #expect(WindowsCaptureScope.containsPixel(point, width: 1000, height: 562))
        #expect(WindowsCaptureScope.desktopPoint(point, rect: rect, pixelWidth: 1000, pixelHeight: 562) == Point(x: -960, y: 440))
        for outside in [Point(x: -1, y: 0), Point(x: 0, y: -1), Point(x: 1000, y: 0), Point(x: 0, y: 562),
                        Point(x: .infinity, y: 0), Point(x: .nan, y: 0)] {
            #expect(!WindowsCaptureScope.containsPixel(outside, width: 1000, height: 562))
        }
        #expect(!WindowsCaptureScope.containsPixel(point, width: 0, height: 562))
    }
}
