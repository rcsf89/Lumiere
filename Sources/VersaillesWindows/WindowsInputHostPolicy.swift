import Foundation
import CWinNative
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

    func authorize(pointer: Bool) throws {
        try Task.checkCancellation()
        try validate(nativeStatus: versailles_win_ui_let_input_through(pointer ? 1 : 0, self == .requiresHost ? 1 : 0))
        try Task.checkCancellation()
    }
}
