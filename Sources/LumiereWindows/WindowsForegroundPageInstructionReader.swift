import LumiereCore
import LumierePlatform

extension WindowsAccessibilityReader: ForegroundPageInstructionReader {
    public func instructionWindowIsCurrent(_ window: WindowCaptureIdentity, matchingTitle title: String?) -> Bool {
        guard !ownProcessIDs.contains(window.pid), allowsPassiveWindowRead, WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(window) else { return false }
        if let title {
            // foregroundWindow(matching:) checks the original HWND before requesting any metadata.
            guard let front = foregroundWindow(matching: window.token), front.pid == window.pid, front.title == title else { return false }
        }
        return allowsPassiveWindowRead && WindowsInteractiveDesktop.isCurrent() && isExactForegroundWindow(window)
    }

    /// A page sweep of a known window must not choose the largest window in the same process.
    /// All native reading with an explicit target uses the existing guarded window-read path.
    public func fullInstructionSnapshot(_ query: AccessibilityQuery, in window: WindowCaptureIdentity,
                                        whileAllowed: @escaping @Sendable () -> Bool) async -> ForegroundPageInstructionSnapshot {
        guard !WindowsLiveVisionPass.sampling, !ownProcessIDs.contains(window.pid), query.app?.pid == window.pid, query.record == .nothing, query.sweep != nil else { return .superseded }
        let allowed: @Sendable () -> Bool = {
            whileAllowed() && self.allowsPassiveWindowRead && WindowsInteractiveDesktop.isCurrent() && isExactForegroundWindow(window)
        }
        guard allowed() else { return .superseded }
        do {
            let tree = try await snapshot(query, selectedWindow: window.token, readAllowed: allowed)
            guard allowed(), tree.app.pid == window.pid, tree.windowCaptureIdentity == window else { return .superseded }
            return .read(Self.instructionPart(tree, requestedDepth: query.maxDepth))
        } catch {
            guard !Task.isCancelled, allowed() else { return .superseded }
            // A busy/expired native lane or actual provider-I/O failure is genuinely unavailable.
            // Missing/mismatching scope, a canceled read or new validation error is not completion.
            if error is WindowsSnapshotReadLane.Failure { return .unavailable }
            if case let .system(operation, _) = error as? LumiereError, operation == "uia.snapshot" { return .unavailable }
            return .superseded
        }
    }
    /// The walker returns at its depth limit without visiting or proving absence of children.
    /// These are coverage facts, not permission to probe for more data or discard real signals.
    static func instructionPart(_ source: AccessibilitySnapshot, requestedDepth: Int) -> AccessibilitySnapshot {
        var tree = source
        if tree.elements.isEmpty || tree.offscreenLeftOut == true || tree.elements.contains(where: { $0.depth >= requestedDepth }) {
            tree.truncated = true
        }
        return tree
    }

}
