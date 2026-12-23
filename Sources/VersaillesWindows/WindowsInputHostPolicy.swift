import Foundation
import WinSDK
import CWinNative
import VersaillesCore
import VersaillesPlatform

/// The caller must state whether an interactive native host is expected; absence cannot be
/// treated as an ordinary success in the GUI. A headless invocation must not borrow a host.
public enum WindowsInputHostPolicy: Equatable, Sendable {
    case requiresHost, headless

    func validate(nativeStatus: Int32) throws {
        switch (self, nativeStatus) {
        case (.requiresHost, 1), (.headless, 0): return
        default: throw InputDispatchRefusal.hostUnavailable
        }
    }

    func authorize(pointer: Bool, at point: Point? = nil) throws {
        try Task.checkCancellation()
        try validate(nativeStatus: versailles_win_ui_let_input_through(pointer ? 1 : 0, self == .requiresHost ? 1 : 0))
        try validateActionWindow(at: point)
        try Task.checkCancellation()
    }

    func validateActionWindow(at point: Point? = nil) throws {
        guard let evidence = ActionWindowContext.current else { return }
        guard let window = foregroundWindow(),
              window.pid == evidence.identity.pid,
              handleValue(window.handle) == evidence.identity.token,
              window.frame == evidence.identity.frame else { throw InputDispatchRefusal.windowChanged }
        if let point {
            guard point.x.isFinite, point.y.isFinite, abs(point.x) < 1e9, abs(point.y) < 1e9,
                  evidence.identity.frame.contains(point),
                  let hit = WindowFromPoint(POINT(x: LONG(point.x), y: LONG(point.y))),
                  let root = GetAncestor(hit, UINT(GA_ROOT)),
                  handleValue(root) == evidence.identity.token else { throw InputDispatchRefusal.windowChanged }
        }
    }
}
