import Foundation
import WinSDK
import VersaillesCore
import CWinNative

/// A refusal ends the classic CLI turn; it is not feedback for another speculative action.
public enum WindowsRunRefusal: Error, Equatable, Sendable {
    case stopped, targetChanged, scopeChange, focusChanged, releaseUnconfirmed
}

public enum WindowsRunInputFence {
    public static func foreground() -> WindowsWindowObservation? {
        foregroundWindow().map { WindowsWindowObservation(pid: $0.pid, token: handleValue($0.handle), frame: $0.frame) }
    }

    public static func check(stopped: Bool, observed: WindowsWindowObservation?, foreground: WindowsWindowObservation?,
                             requiredPID: Int32?, covered: Bool = false) throws {
        if stopped { throw WindowsRunRefusal.stopped }
        guard let observed, let foreground, observed == foreground, !covered,
              requiredPID == nil || requiredPID == observed.pid else { throw WindowsRunRefusal.targetChanged }
    }

    public static func checkTransition(scoped: Bool, action: Action) throws {
        guard scoped else { return }
        switch action {
        case .activate, .openApplication, .openURL: throw WindowsRunRefusal.scopeChange
        default: break
        }
    }

    public static func checkField(approved: ElementID?, current: ElementID?, secure: Bool, enabled: Bool) throws {
        guard let approved, current == approved, !secure, enabled else { throw WindowsRunRefusal.focusChanged }
    }

    /// Reliable even when the covering window belongs to a second window of the same process.
    /// No hit/unknown top-level owner is not permission to click.
    public static func covers(_ point: Point, observed: WindowsWindowObservation?,
                              hostPolicy: WindowsInputHostPolicy) -> Bool {
        guard let observed, point.x.isFinite, point.y.isFinite, abs(point.x) < 1e9, abs(point.y) < 1e9,
              point.x >= observed.frame.minX, point.x < observed.frame.maxX,
              point.y >= observed.frame.minY, point.y < observed.frame.maxY else { return true }
        guard (try? hostPolicy.authorize(pointer: true)) != nil else { return true }
        guard let hit = WindowFromPoint(POINT(x: LONG(point.x), y: LONG(point.y))),
              let root = GetAncestor(hit, UINT(GA_ROOT)) else { return true }
        return handleValue(root) != observed.token
    }
}
