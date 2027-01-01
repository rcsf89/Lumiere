import Foundation

/// A timed-out UIA worker may finish later. Race its single commit callback
/// against retirement, rather than assuming a timeout proves nothing was sent.
/// No target, provider, action, handle or future permission is retained here.
final class WindowsMenuDispatchTicket: @unchecked Sendable {
    private enum State { case pending, entered, retiredBefore, retiredAfter }
    private let lock = NSLock()
    private var state: State = .pending
    var pending: Bool { lock.withLock { state == .pending } }
    func enter() -> Bool {
        lock.withLock {
            guard state == .pending else { return false }
            state = .entered
            return true
        }
    }
    /// True only if a commit may already have reached the native operation.
    func retire() -> Bool {
        lock.withLock {
            switch state {
            case .pending, .retiredBefore: state = .retiredBefore; return false
            case .entered, .retiredAfter: state = .retiredAfter; return true
            }
        }
    }
}
