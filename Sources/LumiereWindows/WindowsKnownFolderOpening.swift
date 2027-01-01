import Foundation
import LumiereCore
import LumierePlatform

/// Pure, injectable orchestration of the one-shot navigation. The proof is platform-private;
/// neither its contents nor any resolved path is part of the outward receipt.
enum WindowsKnownFolderOpening {
    enum Location: Equatable, Sendable {
        case requested, different, unavailable
    }

    struct Preparation<Proof: Sendable>: Sendable {
        let proof: Proof
        let initialWindow: WindowCaptureIdentity
        let location: Location
    }

    enum Dispatch: Sendable {
        case notSent
        case accepted
        case unknownAfterDispatch
    }

    struct Observation: Sendable {
        let location: Location
        let window: WindowCaptureIdentity
        let application: AppRef
    }

    private static func hasIdentity(_ identity: WindowCaptureIdentity) -> Bool {
        let frame = identity.frame
        return identity.pid > 0 && identity.token != 0 &&
            frame.origin.x.isFinite && frame.origin.y.isFinite &&
            frame.size.width.isFinite && frame.size.height.isFinite &&
            frame.size.width > 0 && frame.size.height > 0
    }

    static func run<Proof: Sendable>(
        folder: KnownSystemFolder,
        admissionCurrent: @Sendable () -> Bool,
        prepare: @Sendable () async throws -> Preparation<Proof>,
        validateInitial: @Sendable (WindowCaptureIdentity) -> Bool,
        dispatchOnce: @Sendable (WindowCaptureIdentity) -> Dispatch,
        observeAfter: @Sendable (Proof) async throws -> Observation?,
        validateObserved: @Sendable (WindowCaptureIdentity) -> Bool
    ) async -> KnownFolderOpenResult {
        guard folder != .applications else { return .unsupported }
        guard admissionCurrent(), !Task.isCancelled else { return .notSent }
        // Incomplete/ambiguous baseline is not permission for a blind open.
        let baseline: Preparation<Proof>
        do {
            try Task.checkCancellation()
            baseline = try await prepare()
            try Task.checkCancellation()
        } catch { return .notSent }
        guard baseline.location != .unavailable, hasIdentity(baseline.initialWindow),
              validateInitial(baseline.initialWindow), admissionCurrent(),
              !Task.isCancelled else { return .notSent }
        if baseline.location == .requested { return .alreadyOpen }

        // There is exactly one dispatch site. Anything uncertain from this point
        // is terminal, even when cancellation arrives before post-observation.
        guard admissionCurrent(), !Task.isCancelled else { return .notSent }
        switch dispatchOnce(baseline.initialWindow) {
        case .notSent: return .notSent
        case .unknownAfterDispatch: return .unconfirmed
        case .accepted: break
        }
        do {
            try Task.checkCancellation()
            guard admissionCurrent() else { return .unconfirmed }
            guard let observed = try await observeAfter(baseline.proof),
                  observed.location == .requested,
                  hasIdentity(observed.window),
                  observed.application.pid == observed.window.pid,
                  validateObserved(observed.window), admissionCurrent(), !Task.isCancelled else { return .unconfirmed }
            return .confirmed(application: observed.application, window: observed.window)
        } catch { return .unconfirmed }
    }
}
