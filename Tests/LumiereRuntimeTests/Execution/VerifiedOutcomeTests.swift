import Testing
@testable import LumiereRuntime

@Suite("Verified-done outcome taxonomy")
struct VerifiedOutcomeTests {
    private func classify(
        _ terminal: StepTerminal, effect: Bool, uncertain: Bool = false,
        already: Bool = false, evidence: VerificationEvidence = .none,
        refused: Bool = false, expectsEffect: Bool = true
    ) -> VerifiedOutcomeAssessment {
        .classify(.init(terminal: terminal, effectApplied: effect,
                        hasUncertainEffect: uncertain, goalAlreadySatisfied: already,
                        evidence: evidence, refusedUntouched: refused,
                        expectsEffect: expectsEffect))
    }

    @Test("dispatch alone is uncertain, never verified, and re-observes before deciding")
    func dispatchOnly() {
        for evidence in [VerificationEvidence.none, .dispatchOnly, .screenChanged] {
            let a = classify(.success, effect: true, evidence: evidence)
            #expect(a.outcome == .uncertain)
            #expect(a.nextStep == .reobserveBeforeDeciding)
            #expect(!a.mayBlindRetry && !a.authorizesDependentStep)
        }
    }

    @Test("observed effects are verified and authorise dependent steps")
    func verified() {
        for evidence in [VerificationEvidence.readback, .typedReceipt] {
            let a = classify(.success, effect: true, evidence: evidence)
            #expect(a.outcome == .verified && a.nextStep == .proceed)
            #expect(a.authorizesDependentStep && !a.mayBlindRetry)
        }
    }

    @Test("goal already satisfied is verified but authorises no dependent step")
    func alreadySatisfied() {
        let a = classify(.success, effect: false, already: true)
        #expect(a.outcome == .verified && a.evidence == .alreadySatisfied)
        #expect(a.nextStep == .reportAlreadySatisfied && !a.authorizesDependentStep)
    }

    @Test("uncertain effect fences every terminal state")
    func uncertainFence() {
        for terminal in StepTerminal.allCases {
            let a = classify(terminal, effect: true, uncertain: true, evidence: .typedReceipt)
            #expect(a.outcome == .uncertain && a.nextStep == .askOrReport)
            #expect(!a.mayBlindRetry)
        }
    }

    @Test("failed with a partial effect is uncertain; failed untouched may replan")
    func failed() {
        #expect(classify(.failed, effect: true).outcome == .uncertain)
        let untouched = classify(.failed, effect: false, refused: true)
        #expect(untouched.outcome == .failed && untouched.nextStep == .replanAfterReobserve)
        #expect(classify(.skipped, effect: false).outcome == .failed)
    }

    @Test("cancelled after applying is uncertain; cancelled untouched stops")
    func cancelled() {
        #expect(classify(.cancelled, effect: true).outcome == .uncertain)
        let clean = classify(.cancelled, effect: false)
        #expect(clean.outcome == .failed && clean.nextStep == .stop)
    }

    @Test("contradictory evidence is uncertain, not verified")
    func contradictory() {
        #expect(classify(.success, effect: false, evidence: .typedReceipt).outcome == .uncertain)
        #expect(classify(.success, effect: true, already: true).outcome == .uncertain)
    }

    @Test("failed/skipped/cancelled with readback but no applied effect is uncertain, never 'nothing altered'")
    func nonSuccessWithVerificationEvidence() {
        for terminal in [StepTerminal.failed, .skipped, .cancelled] {
            for evidence in [VerificationEvidence.readback, .typedReceipt, .alreadySatisfied] {
                let a = classify(terminal, effect: false, evidence: evidence)
                #expect(a.outcome == .uncertain && a.nextStep == .askOrReport)
                #expect(!a.portugueseMessage.contains("Nada foi alterado"))
                #expect(a.terminal == terminal)
            }
        }
    }

    @Test("refused-untouched fences contradictory claims; clean refusal may replan")
    func refusedUntouched() {
        let clean = classify(.failed, effect: false, refused: true)
        #expect(clean.outcome == .failed && clean.nextStep == .replanAfterReobserve)
        #expect(classify(.failed, effect: true, refused: true).outcome == .uncertain)
        #expect(classify(.failed, effect: false, evidence: .readback, refused: true).outcome == .uncertain)
        #expect(classify(.success, effect: true, evidence: .readback, refused: true).outcome == .uncertain)
        #expect(classify(.success, effect: false, refused: true, expectsEffect: false).outcome == .uncertain)
    }

    @Test("skipped and cancelled wording does not claim failure")
    func skippedCancelledWording() {
        let skipped = classify(.skipped, effect: false)
        #expect(skipped.outcome == .failed && skipped.nextStep == .replanAfterReobserve)
        #expect(skipped.portugueseMessage.contains("saltada"))
        #expect(!skipped.portugueseMessage.contains("Não consegui"))
        let cancelled = classify(.cancelled, effect: false)
        #expect(cancelled.portugueseMessage.contains("cancelada"))
        #expect(!cancelled.portugueseMessage.contains("Não consegui"))
        #expect(classify(.failed, effect: false).portugueseMessage.contains("Não consegui concluir"))
    }

    @Test("a wait has no effect to verify")
    func wait() {
        let a = classify(.success, effect: false, expectsEffect: false)
        #expect(a.outcome == .verified && a.nextStep == .proceed)
    }

    @Test("PT-PT uncertain wording claims no effect and promises no retry")
    func portuguese() {
        let message = classify(.success, effect: true, evidence: .dispatchOnly).portugueseMessage
        #expect(message.contains("Não consegui confirmar"))
        #expect(message.contains("Não a repeti"))
    }
}
