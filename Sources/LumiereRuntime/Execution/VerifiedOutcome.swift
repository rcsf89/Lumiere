import LumiereCore

/// Verified-done taxonomy for one executed step.
///
/// Dispatch is not verification. A step is only `.verified` when the
/// expected effect was independently observed (a readback, a typed
/// receipt, or the goal already holding before any mutation). A step
/// whose dispatch was merely accepted, or whose effect may partly have
/// happened, is `.uncertain`: it must never be blindly retried — the
/// screen is re-observed first, or the person is told in PT-PT. A step
/// that provably applied nothing is `.failed` and may be replanned
/// after a fresh observation.
///
/// This model is pure: no platform, model or screen access. Callers
/// supply the evidence they already collected.
public enum VerifiedOutcome: String, CaseIterable, Hashable, Sendable {
    case verified
    case uncertain
    case failed
}

/// How the expected effect of a step was (or was not) observed.
public enum VerificationEvidence: String, CaseIterable, Hashable, Sendable {
    /// Nothing was observed about the effect.
    case none
    /// The input was accepted by the platform; the effect itself was
    /// not observed. This is never proof the step did what was asked.
    case dispatchOnly
    /// Something on screen changed, but not necessarily the expected
    /// effect. A sign, not a verification.
    case screenChanged
    /// The expected state was read back from the target itself
    /// (for example the written text seen in the field).
    case readback
    /// A bound, typed receipt independently confirmed the exact
    /// expected state transition on the approved element.
    case typedReceipt
    /// The goal already held, independently observed, and no mutation
    /// was attempted.
    case alreadySatisfied

    // The platform has already compared the executable with the requested
    // target. Reject a missing or internally inconsistent foreground receipt.
    static func confirmedForeground(_ app: AppRef, window: WindowCaptureIdentity) -> Bool {
        guard let id = app.bundleID, !id.isEmpty else { return false }
        return app.pid > 0 && app.pid == window.pid && window.token != 0 &&
            window.frame.size.width > 0 && window.frame.size.height > 0
    }

    /// Whether this evidence alone can support a `.verified` outcome.
    public var isVerification: Bool {
        switch self {
        case .readback, .typedReceipt, .alreadySatisfied: true
        case .none, .dispatchOnly, .screenChanged: false
        }
    }
}

/// What may happen next after an assessed step. No case ever permits
/// blindly repeating the same step.
public enum VerifiedNextStep: String, CaseIterable, Hashable, Sendable {
    /// Verified effect: the plan may continue.
    case proceed
    /// Verified no-op (goal already held): report it; a dependent
    /// step is not authorised by a state that was already true.
    case reportAlreadySatisfied
    /// Uncertain: look at the screen again before deciding anything.
    /// The same step must not be repeated on the old observation.
    case reobserveBeforeDeciding
    /// Uncertain with no safe automatic check left: tell the person
    /// and stop. Never retry.
    case askOrReport
    /// Failed with nothing applied: a new plan may be made from a
    /// fresh observation.
    case replanAfterReobserve
    /// Cancelled before anything was applied: stop.
    case stop
}

/// Terminal state of a step, mirroring `ActionOutcome` without the
/// failure reason (reasons may carry screen text; the taxonomy must
/// not).
public enum StepTerminal: String, CaseIterable, Hashable, Sendable {
    case success
    case failed
    case skipped
    case cancelled
}

/// Evidence about one finished step, as collected by the executor.
public struct VerifiedOutcomeInput: Hashable, Sendable {
    public var terminal: StepTerminal
    /// A side effect was applied, or conservatively fenced as applied.
    public var effectApplied: Bool
    /// Dispatch may already have changed the target and no receipt
    /// settles whether it did.
    public var hasUncertainEffect: Bool
    /// The goal was independently observed already holding, with no
    /// mutation attempted.
    public var goalAlreadySatisfied: Bool
    public var evidence: VerificationEvidence
    /// Refused before anything reached the screen.
    public var refusedUntouched: Bool
    /// False only for steps with no screen effect to verify (a wait).
    public var expectsEffect: Bool

    public init(
        terminal: StepTerminal,
        effectApplied: Bool,
        hasUncertainEffect: Bool = false,
        goalAlreadySatisfied: Bool = false,
        evidence: VerificationEvidence = .none,
        refusedUntouched: Bool = false,
        expectsEffect: Bool = true
    ) {
        self.terminal = terminal
        self.effectApplied = effectApplied
        self.hasUncertainEffect = hasUncertainEffect
        self.goalAlreadySatisfied = goalAlreadySatisfied
        self.evidence = evidence
        self.refusedUntouched = refusedUntouched
        self.expectsEffect = expectsEffect
    }
}

/// The assessed outcome of one step and what may happen next.
public struct VerifiedOutcomeAssessment: Hashable, Sendable {
    public var outcome: VerifiedOutcome
    public var evidence: VerificationEvidence
    public var nextStep: VerifiedNextStep
    /// Terminal state the assessment was classified from, so wording
    /// can tell a skipped or cancelled step from a failed one.
    public var terminal: StepTerminal

    public init(outcome: VerifiedOutcome, evidence: VerificationEvidence,
                nextStep: VerifiedNextStep, terminal: StepTerminal = .success) {
        self.outcome = outcome
        self.evidence = evidence
        self.nextStep = nextStep
        self.terminal = terminal
    }

    /// Blindly repeating the same step is never the next step, in any
    /// outcome. A failed step may only be replanned from a fresh
    /// observation; an uncertain step must be re-observed or reported.
    public var mayBlindRetry: Bool { false }

    /// Whether a dependent step may build on this result.
    public var authorizesDependentStep: Bool { nextStep == .proceed }

    /// PT-PT wording for the person. The uncertain wording never
    /// claims the effect happened and never promises a retry.
    public var portugueseMessage: String {
        switch outcome {
        case .verified:
            nextStep == .reportAlreadySatisfied
                ? "Já estava como pediste. Não alterei nada."
                : "Feito. Confirmei o resultado."
        case .uncertain:
            "Não consegui confirmar se a ação teve efeito. Não a repeti; verifica o estado da aplicação."
        case .failed:
            switch terminal {
            case .skipped: "Essa ação foi saltada. Nada foi alterado."
            case .cancelled: "Essa ação foi cancelada. Nada foi alterado."
            case .success, .failed:
                "Não consegui concluir essa ação. Nada foi alterado."
            }
        }
    }

    /// Classifies one finished step from its collected evidence.
    ///
    /// Order matters: uncertainty fences everything, an already-held
    /// goal is verified without authorising dependent steps, and a
    /// nominal success with only dispatch/screen-change evidence is
    /// uncertain until re-observed — never verified.
    public static func classify(_ input: VerifiedOutcomeInput) -> VerifiedOutcomeAssessment {
        let evidence = input.goalAlreadySatisfied && input.evidence == .none
            ? VerificationEvidence.alreadySatisfied
            : input.evidence

        if input.hasUncertainEffect {
            return .init(outcome: .uncertain, evidence: evidence,
                         nextStep: .askOrReport, terminal: input.terminal)
        }

        if input.refusedUntouched,
           input.effectApplied || evidence.isVerification || input.terminal == .success {
            // Refused before anything reached the screen cannot also
            // have applied an effect, produced a receipt, or succeeded:
            // contradictory evidence fences to uncertain.
            return .init(outcome: .uncertain, evidence: evidence,
                         nextStep: .askOrReport, terminal: input.terminal)
        }

        switch input.terminal {
        case .success:
            if input.goalAlreadySatisfied || evidence == .alreadySatisfied {
                // A no-op claim with an applied effect is contradictory:
                // do not call it verified.
                guard !input.effectApplied else {
                    return .init(outcome: .uncertain, evidence: evidence, nextStep: .askOrReport, terminal: input.terminal)
                }
                return .init(outcome: .verified, evidence: .alreadySatisfied,
                             nextStep: .reportAlreadySatisfied, terminal: input.terminal)
            }
            if !input.expectsEffect {
                return .init(outcome: .verified, evidence: evidence, nextStep: .proceed, terminal: input.terminal)
            }
            if evidence.isVerification {
                guard input.effectApplied else {
                    // A receipt for an effect that was never applied is
                    // contradictory evidence, not a verification.
                    return .init(outcome: .uncertain, evidence: evidence, nextStep: .askOrReport, terminal: input.terminal)
                }
                return .init(outcome: .verified, evidence: evidence, nextStep: .proceed, terminal: input.terminal)
            }
            // Dispatch accepted (or something changed) is not the
            // expected effect observed.
            return .init(outcome: .uncertain, evidence: evidence,
                         nextStep: .reobserveBeforeDeciding, terminal: input.terminal)
        case .failed, .skipped, .cancelled:
            if input.effectApplied {
                // A partial effect may already be on screen.
                return .init(outcome: .uncertain, evidence: evidence,
                             nextStep: .askOrReport, terminal: input.terminal)
            }
            if evidence.isVerification {
                // A readback/receipt for an effect that supposedly
                // never applied, on a step that did not succeed, is
                // contradictory: something may have changed, so this
                // is uncertain — never "nothing was altered".
                return .init(outcome: .uncertain, evidence: evidence,
                             nextStep: .askOrReport, terminal: input.terminal)
            }
            return .init(outcome: .failed, evidence: evidence,
                         nextStep: input.terminal == .cancelled
                             ? .stop : .replanAfterReobserve,
                         terminal: input.terminal)
        }
    }
}
