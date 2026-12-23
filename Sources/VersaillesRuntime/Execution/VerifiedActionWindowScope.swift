import Foundation
import VersaillesCore
import VersaillesPlatform

/// Per-turn ownership, distinct from the per-primitive HWND/geometry check. A new picture can update
/// geometry of the same window, but cannot silently hand the turn to a different application/window.
struct VerifiedActionWindowScope: Sendable {
    private enum Binding: Sendable {
        case none
        case window(pid: Int32, token: Int)
        case expectedApplication(AppRef)
        case unknownDestination
    }
    private var binding: Binding = .none

    static func navigation(_ action: Action) -> Bool {
        switch action {
        case .activate, .openApplication, .openURL: return true
        default: return false
        }
    }

    static func requiresWindow(_ step: ActionStep) -> Bool {
        if navigation(step.action) { return false }
        if case .wait = step.action { return false }
        if case let .press(combo) = step.action, step.origin == .fastPath,
           ["volume-up", "volume-down", "volume-mute", "media-play-pause", "media-next", "media-previous"].contains(combo.key) {
            return false // only recognised local, global hardware controls
        }
        return true
    }

    mutating func authorize(_ step: ActionStep, snapshot: AccessibilitySnapshot?,
                            focusedApplication: AppRef?, target: ScreenElement?, dropTarget: ScreenElement?,
                            explicitNavigation: Bool) throws -> ActionWindowEvidence? {
        let goesElsewhere = Self.navigation(step.action)
        if goesElsewhere && !explicitNavigation { throw InputDispatchRefusal.windowChanged }
        if !goesElsewhere && !Self.requiresWindow(step) { return nil }

        guard let snapshot, let identity = snapshot.windowCaptureIdentity else {
            // Opening an explicitly requested app or address alone is a legitimate screenless task.
            if goesElsewhere { return nil }
            throw InputDispatchRefusal.windowChanged
        }
        guard snapshot.app.pid == identity.pid,
              focusedApplication == nil || focusedApplication?.pid == identity.pid,
              target == nil || target?.app?.pid == identity.pid,
              dropTarget == nil || dropTarget?.app?.pid == identity.pid,
              identity.pid > 0, identity.token != 0 else { throw InputDispatchRefusal.windowChanged }

        if !goesElsewhere {
            switch binding {
            case .none: break
            case let .window(pid, token):
                guard identity.pid == pid, identity.token == token else { throw InputDispatchRefusal.windowChanged }
            case let .expectedApplication(app):
                guard Self.matches(snapshot.app, app) else { throw InputDispatchRefusal.windowChanged }
            case .unknownDestination: throw InputDispatchRefusal.windowChanged
            }
        }
        binding = .window(pid: identity.pid, token: identity.token)
        let root = snapshot.elements.first(where: { $0.depth == 0 && $0.parent == nil })?.id
        return ActionWindowEvidence(identity: identity, rootElement: root)
    }

    mutating func navigationApplied(_ action: Action, opened: AppRef?, urlApplication: AppRef?) {
        switch action {
        case .openApplication:
            binding = opened.map(Binding.expectedApplication) ?? .unknownDestination
        case let .activate(app):
            binding = .expectedApplication(app)
        case .openURL:
            if let urlApplication {
                binding = .expectedApplication(urlApplication)
            } else if case .window = binding {
                // Default handlers have no proven returned app. Subsequent actions may still stay in
                // the observed window; adopting any other one would require an explicit app choice.
            } else {
                binding = .unknownDestination
            }
        default: break
        }
    }

    static func matches(_ live: AppRef, _ expected: AppRef) -> Bool {
        if let a = live.bundleID, let b = expected.bundleID {
            return a.caseInsensitiveCompare(b) == .orderedSame
        }
        return expected.pid > 0 && live.pid == expected.pid
    }
}
