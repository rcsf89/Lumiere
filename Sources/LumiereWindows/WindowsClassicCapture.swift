import Foundation
import LumiereCore
import LumierePlatform
import LumiereRuntime

/// The classic CLI can only produce a model-facing observation from a verified window.
public struct WindowsClassicObservation: Sendable {
    public let frame: ScreenFrame
    public let snapshot: AccessibilitySnapshot
    public let window: WindowsWindowObservation
}

/// The classic loop does not share the GUI's lifecycle, but requires the same complete
/// redaction evidence, HWND association and fresh scope before releasing either pixels or text.
public final class WindowsClassicCapture: Sendable {
    private let gate = WindowsCaptureGate()
    private let reader: WindowsAccessibilityReader
    private let agent: AgentProcessIdentity

    public init(reader: WindowsAccessibilityReader, agent: AgentProcessIdentity) {
        self.reader = reader
        self.agent = agent
    }
    public func invalidate() { gate.invalidate() }

    public func observe(screen: WindowsScreenSource, configuration: CaptureConfiguration,
                        appPID: Int32?, generation: UInt64) async throws -> WindowsClassicObservation {
        invalidate()
        try WindowsCaptureScope.validateAgentDisplay(configuration.display)
        guard generation > 0 else { throw WindowsCaptureGate.unavailable }
        gate.open(generation)
        do {
            guard !reader.isOwnForegroundWindow() else { throw WindowsCaptureGate.unavailable }
            let (app, observation) = try WindowsCaptureGate.target(excluding: reader.ownProcessIDs)
            // --app-pid never authorises another window. With no option the *current* external
            // foreground is chosen for this step, not a monitor or a background application.
            try Self.requireTarget(app, expectedPID: appPID, agent: agent)
            func checkScope() throws {
                try gate.check(generation)
                guard !reader.isOwnForegroundWindow() else { throw WindowsCaptureGate.unavailable }
                try observation.requireSame(as: WindowsCaptureGate.target(excluding: reader.ownProcessIDs).1)
                try screen.validateWindow(observation)
                try observation.requireSame(as: WindowsCaptureGate.target(excluding: reader.ownProcessIDs).1)
                try gate.check(generation)
            }
            func readCoverage() async throws -> Set<Rect> {
                try checkScope()
                let tree = try await reader.snapshot(AccessibilityQuery(app: app, maxElements: 400, maxDepth: 12,
                    interactiveOnly: false, includeOffscreen: true), selectedWindow: observation.token, readAllowed: nil,
                    includePrivacyMaskEvidence: true)
                try checkScope()
                return try Self.verifiedCoverage(tree, window: observation, agent: agent)
            }

            let before = try await readCoverage()
            try checkScope()
            var frame = try screen.captureWindow(pid: app.pid, maxDimension: configuration.maxDimension,
                                                 format: configuration.format, maskRects: Array(before), observation: observation, verifyPermit: checkScope)
            try checkScope()
            // Keep the classic action tree limited to interactive on-screen elements; it is
            // not the full tree used to check redaction coverage and is never read across the desktop.
            let snapshot = try await reader.snapshot(AccessibilityQuery(app: app, maxElements: 200, maxDepth: 10,
                interactiveOnly: true, includeOffscreen: false), selectedWindow: observation.token)
            try checkScope()
            let after = try await readCoverage()
            try WindowsCaptureGate.requireMatchingMasks(before, after)
            frame.verifiedWindowCapture = VerifiedWindowCapture(window: observation.captureIdentity, generation: generation)
            try Self.requirePair(frame: frame, snapshot: snapshot, window: observation, generation: generation)
            let result = WindowsClassicObservation(frame: frame, snapshot: snapshot, window: observation)
            try validate(result)
            return result
        } catch {
            invalidate()
            throw error
        }
    }

    /// Synchronous last check, called after preparing the prompt and before any frame save/model request.
    public func validate(_ result: WindowsClassicObservation) throws {
        let version = try gate.ticket()
        try Self.requirePair(frame: result.frame, snapshot: result.snapshot, window: result.window, generation: version)
        guard !reader.isOwnForegroundWindow(), let capture = result.frame.verifiedWindowCapture,
              gate.maySend(capture, reader: reader) else { throw WindowsCaptureGate.unavailable }
    }

    static func requireTarget(_ app: AppRef?, expectedPID: Int32?, agent: AgentProcessIdentity) throws {
        guard let app, app.pid > 0, expectedPID == nil || expectedPID == app.pid,
              !agent.matches(app), !SurfaceClassifier.isPasswordManagerSurface(app: app) else {
            throw WindowsCaptureGate.unavailable
        }
    }

    static func verifiedCoverage(_ tree: AccessibilitySnapshot, window: WindowsWindowObservation,
                                 agent: AgentProcessIdentity) throws -> Set<Rect> {
        guard tree.windowCaptureIdentity == window.captureIdentity else { throw WindowsCaptureGate.unavailable }
        try requireTarget(tree.app, expectedPID: window.pid, agent: agent)
        // If a recognised private/own surface is embedded in the window, simple password rectangles
        // do not prove coverage of that whole surface. Refuse rather than sending its pixels.
        guard !tree.elements.contains(where: {
            agent.matches($0.app) || SurfaceClassifier.isPasswordManagerSurface(app: $0.app)
        }) else { throw WindowsCaptureGate.unavailable }
        return try WindowsCaptureGate.masks(for: tree, covering: window)
    }

    static func requirePair(frame: ScreenFrame, snapshot: AccessibilitySnapshot, window: WindowsWindowObservation,
                            generation: UInt64) throws {
        guard frame.verifiedWindowCapture == VerifiedWindowCapture(window: window.captureIdentity, generation: generation),
              frame.frameInPoints == window.frame, snapshot.app.pid == window.pid,
              snapshot.windowCaptureIdentity == window.captureIdentity else {
            throw WindowsCaptureGate.unavailable
        }
    }

    /// The model receives no native window token, raw value, or text from a recognised secure field.
    /// Embedded own/password-manager elements and their descendants are excluded even when the owner
    /// is absent on a child. Other visible labels receive the same text redaction as typed requests.
    public static func elementDirectory(_ snapshot: AccessibilitySnapshot, agent: AgentProcessIdentity,
                                        redactor: PrivacyRedactor) -> String {
        guard !agent.matches(snapshot.app), !SurfaceClassifier.isPasswordManagerSurface(app: snapshot.app) else {
            return "(no eligible window)"
        }
        var excluded = Set(snapshot.elements.filter {
            agent.matches($0.app) || SurfaceClassifier.isPasswordManagerSurface(app: $0.app)
        }.map(\.id))
        let children = Dictionary(grouping: snapshot.elements.compactMap { element -> (ElementID, ElementID)? in
            element.parent.map { ($0, element.id) }
        }, by: { $0.0 })
        var pending = Array(excluded)
        while let parent = pending.popLast() {
            for (_, child) in children[parent, default: []] where excluded.insert(child).inserted {
                pending.append(child)
            }
        }
        let lines = snapshot.elements.filter { !excluded.contains($0.id) }.prefix(50).map { element in
            let secure = SurfaceClassifier.isSecureTextField(element) || element.subrole == "AXSecureTextField"
            let name = secure ? "[SECURE FIELD]" : (element.title ?? element.label ?? "")
            let focused = element.isFocused ? " [FOCUSED]" : ""
            return "- @\(element.id.rawValue) \(element.role.rawValue) \"\(redactor.redactText(name).text)\"\(focused)"
        }
        return lines.isEmpty ? "(none observed)" : redactor.redactText(lines.joined(separator: "\n")).text
    }
}
