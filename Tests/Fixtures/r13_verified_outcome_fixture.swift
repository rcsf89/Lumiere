// Standalone logic fixture for the verified-done taxonomy.
// Compile with the pure model, no package needed:
//   swiftc Sources/LumiereRuntime/Execution/VerifiedOutcome.swift \
//          Tests/Fixtures/r13_verified_outcome_fixture.swift -o /tmp/r13_verified
import Foundation

var assertions = 0
func check(_ condition: Bool, _ label: String) {
    assertions += 1
    if !condition {
        FileHandle.standardError.write(Data("FAIL: \(label)\n".utf8))
        exit(1)
    }
}

func classify(_ terminal: StepTerminal, effect: Bool, uncertain: Bool = false,
              already: Bool = false, evidence: VerificationEvidence = .none,
              refused: Bool = false, expectsEffect: Bool = true) -> VerifiedOutcomeAssessment {
    .classify(.init(terminal: terminal, effectApplied: effect,
                    hasUncertainEffect: uncertain, goalAlreadySatisfied: already,
                    evidence: evidence, refusedUntouched: refused,
                    expectsEffect: expectsEffect))
}

@main
struct R13VerifiedOutcomeFixture {
    static func main() {
    // Exhaustive sweep: no input combination may ever permit a blind retry,
    // and verified always requires verification evidence (or a no-effect wait).
    for terminal in StepTerminal.allCases {
        for effect in [false, true] {
            for uncertain in [false, true] {
                for already in [false, true] {
                    for evidence in VerificationEvidence.allCases {
                        let a = classify(terminal, effect: effect, uncertain: uncertain,
                                         already: already, evidence: evidence)
                        check(!a.mayBlindRetry, "blind retry never permitted")
                        if uncertain {
                            check(a.outcome == .uncertain && a.nextStep == .askOrReport,
                                  "uncertain fences \(terminal)")
                        }
                        if a.outcome == .verified {
                            check(terminal == .success, "only success verifies")
                            check(a.evidence.isVerification, "verified needs verification evidence")
                        }
                        if a.authorizesDependentStep {
                            check(a.outcome == .verified && a.nextStep == .proceed,
                                  "dependent step only after verified proceed")
                        }
                    }
                }
            }
        }
    }

    check(classify(.success, effect: true, evidence: .dispatchOnly).nextStep == .reobserveBeforeDeciding,
          "dispatch-only re-observes")
    check(classify(.success, effect: true, evidence: .screenChanged).outcome == .uncertain,
          "screen change is not verification")
    check(classify(.success, effect: true, evidence: .readback).outcome == .verified, "readback verifies")
    check(classify(.success, effect: true, evidence: .typedReceipt).outcome == .verified, "typed receipt verifies")
    check(classify(.success, effect: false, already: true).nextStep == .reportAlreadySatisfied,
          "already satisfied reports without dependent step")
    check(classify(.failed, effect: true).outcome == .uncertain, "partial failure is uncertain")
    check(classify(.failed, effect: false, refused: true).nextStep == .replanAfterReobserve,
          "untouched failure replans after re-observation")
    check(classify(.cancelled, effect: false).nextStep == .stop, "clean cancel stops")
    check(classify(.success, effect: false, expectsEffect: false).outcome == .verified, "wait verifies")
    check(classify(.success, effect: true, evidence: .dispatchOnly).portugueseMessage
            .contains("Não a repeti"), "PT-PT uncertain wording")
    // Garu review: non-success + verification evidence + no applied
    // effect is contradictory -> uncertain, never "nothing altered".
    for terminal in [StepTerminal.failed, .skipped, .cancelled] {
        for evidence in [VerificationEvidence.readback, .typedReceipt, .alreadySatisfied] {
            let a = classify(terminal, effect: false, evidence: evidence)
            check(a.outcome == .uncertain && a.nextStep == .askOrReport,
                  "contradictory \(terminal)/\(evidence) uncertain")
            check(!a.portugueseMessage.contains("Nada foi alterado"),
                  "contradictory \(terminal) claims nothing altered")
            check(a.terminal == terminal, "assessment carries terminal")
        }
    }
    // refusedUntouched is a fence, not decoration.
    check(classify(.failed, effect: false, refused: true).outcome == .failed,
          "clean refusal failed/replan")
    check(classify(.failed, effect: true, refused: true).outcome == .uncertain,
          "refused + applied effect uncertain")
    check(classify(.failed, effect: false, evidence: .readback, refused: true).outcome == .uncertain,
          "refused + readback uncertain")
    check(classify(.success, effect: true, evidence: .readback, refused: true).outcome == .uncertain,
          "refused + success uncertain")
    // Skipped/cancelled wording must not say failure.
    check(classify(.skipped, effect: false).portugueseMessage.contains("saltada"),
          "skipped wording")
    check(!classify(.skipped, effect: false).portugueseMessage.contains("Não consegui"),
          "skipped is not failure wording")
    check(classify(.cancelled, effect: false).portugueseMessage.contains("cancelada"),
          "cancelled wording")

    print("r13_verified_outcome_fixture: \(assertions) assertions passed")
    }
}
