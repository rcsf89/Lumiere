# Windows upstream integration — QA handoff (25 December 2026)

**Status: not executed.** Reviewed source revision: `c290c1142fc559269ced2556826e597c95997ae3`. Previous English-documentation baseline: `655be52248e287c54aa6a2b97d3a465aab8ab2ad`. This guide concerns the selective upstream integration and subsequent Windows safety adaptations, not the entire application.

The review used source inspection, patch applicability, whitespace checks and Swift frontend syntax checks on changed files. **Syntax parsing is not type checking, native C/C++ compilation, linking, execution or a passing test.** All automated and manual cases below remain unexecuted for this revision. Earlier test counts do not carry over. Do not mark the application ready for public testing on the strength of this review.

## 1. Controlled setup and recorded provenance

Follow [controlled Windows validation](qa-windows-isolado.md) and [build provenance](qa-build-proveniencia.md). Obtain explicit approval separately for building, launching/installing and exercising real devices or external services. Use a disposable, approved Windows x64 environment, with a standard local test account, a reviewed clean checkout, a pinned Swift 6.4 toolchain, MSVC 2022 and matching Windows SDK. Do not install or run the application on the operator's usual computer. Do not enable GitHub Actions. Keep network egress blocked and prohibit host folder, clipboard, device and account sharing. Use a local fake provider, test-only audio and dummy windows/documents; no personal history, actual credentials, paid accounts or transactions. If guest hardware, a second session or a native provider cannot be reproduced safely, mark the corresponding case BLOCKED.

In the approved test checkout, record the exact revision and verify that the commands refer to the unmodified reviewed source (a later approved descendant may include further changes):

```powershell
git rev-parse HEAD
git status --porcelain=v1
git diff --check
```

Record Windows edition/build, architecture, toolchain/SDK versions and checksums, locale, Windows short-time preference, display scale, test account type, audio-device capabilities and isolation state. Store evidence locally as redacted logs and counters. No raw microphone stream, credential value, personal path or screenshot containing real data belongs in the report.

## 2. Repeatable automated regression gates

In a separately authorised build/test environment only, the repository's Windows wrapper and per-target filters are the same entry points used by the existing Windows workflow. A build creates test bundles as well as native shims; do not copy bundles from previous revisions. Use the wrapper after authenticating the installed toolchain, capture each exit code and stop on failure. Do not edit the wrapper to evade a missing dependency.

```powershell
.\scripts\build-windows.cmd build --build-system native --build-tests
if ($LASTEXITCODE -ne 0) { throw "Build failed" }
foreach ($target in @(
    'LumiereCoreTests',
    'LumierePlatformTests',
    'LumiereProvidersTests',
    'LumiereRuntimeTests',
    'LumiereWindowsTests'
)) {
    .\scripts\build-windows.cmd test --build-system native --skip-build --filter $target
    if ($LASTEXITCODE -ne 0) { throw "Regression target failed: $target" }
}
```

The existing Windows workflow excludes `wordsThatKeepChangingNeverPayForADraft` from its Runtime command. Include it in the initial authorised attempt; if that specific pre-existing hang is reproduced, record its evidence and rerun that target with `--skip wordsThatKeepChangingNeverPayForADraft`. The exclusion remains an unresolved case, not a pass. Verify the test runner actually discovers the suites, completes each test and reports counts/failures/exclusions. The target filter name is not a test count. The macOS fixture changes are outside Windows QA; their platform regression remains separate.

For a narrower diagnostic rerun, after the same successful build, use `--filter <SuiteName>` with the exact source identifiers in the table (for example `--filter WindowsMinimizeShortcutTests`). These are Swift test suite/function names, not claims that they ran:

| Target | Suite and exact test cases relevant to the round |
|---|---|
| LumiereCoreTests | `PortugueseVetoTests`: `leadingVetoNeverPlansOrActs`, `withdrawalsStopLocally`, `otherTargetsAndQuotedRequestsAreNotWithdrawals`, `punctuationAndLiteralContentArePreserved`. |
| LumiereCoreTests | `ConfirmationQuestionTests`: `modifierKeysAreNamedForThisKeyboard`, `passwordValueIsNeverShown`, `aSecretInTheValueIsRedacted`. |
| LumiereCoreTests | `SubscriptionConsentAndCredentialTests`: `confirmationDoesNotEchoTheCredential`, `ordinaryTextSurvives`, `paidFollowDoesNotBecomeAFreeFollow`, `dialogPriceIsExplainedWithoutReadingItsTextAloud`, `unrelatedControlsAreNotReclassified`. |
| LumiereCoreTests | `KeyboardActivationRiskTests`: `keysKeepAtLeastTheRiskOfTheClick`, `coordinateTypingCannotClickAButton`, `ordinaryEditingAndSafeControlsKeepTheirRules`. |
| LumierePlatformTests | Whole target: regression of shared platform/input contracts; no new tests in this target in the reviewed delta. |
| LumiereProvidersTests | `StopReasonTests`: `openAICompatible`, `toolCallNeedsTerminalReasonAndDone`, `transportEofCannotCommitToolCall`, `gemini`, `anthropic` (includes Claude Code stream-state mapping). Mock transport only. |
| LumiereRuntimeTests | `GenerationCutOffTests`: `streamEnd`, `guardedPlanCannotPublishActionOrDoneFromCut`, `guardedPlanCommitsAfterProviderSuccess`, `noRetryForCut`. |
| LumiereRuntimeTests | `WindowsShortcutTests`: `windowsStartAndEndAreReadByTheirCanonicalName`, `guardedStreamCannotReleaseShortcutWhenCut`, `outsideWindowsControlStaysControl`. |
| LumiereRuntimeTests | `PortugueseStopListenerTests`: `stopsInsteadOfStartingADeniedDirection`, `correctionRemainsADirection`, `withdrawsRunningRequestWithoutApproval`. Also rerun existing `ContinuousDirectionTests` and `NegatedCommandTests` (the latter belongs to Core). |
| LumiereRuntimeTests | `ApprovedPlaceTests`: `typingAtAButtonNeverActivatesIt`, `failedFocusOnAButtonNeverFallsBackToClick`. |
| LumiereRuntimeTests | `SessionCoordinatorTests`: `approvalInLockedSessionIsCancelled`, `overlayDenyInLockedSessionIsCancelled`, `inactiveSessionDropsTranscriptAndHeld`. |
| LumiereRuntimeTests | `MicrophoneTailTests`: `forgetAllLeavesNothingToHandOn`. `SharedMicrophoneTests`: `suspendClosesWhoeverListensAndUnlockingReopensNothing`, `suspendWithNothingOpenStillLatches`, `suspendClosesAHandover`, `suspendClosesWhatWasOpenedAhead`, `aHandoverWhileSuspendedLeavesNothingOpen`, `suspendWhileOpeningAheadClosesWhatOpens`, `suspendWhileAStartIsOpeningRefusesIt`. |
| LumiereRuntimeTests | `LocalClockFormatTests`: `preferredLanguageDeterminesClock`, `explicitWindowsUserFormatWins`, `unavailableOrInvalidFormatFallsBack`. |
| LumiereWindowsTests | `WindowsUIActionAdmissionTests.failClosed`; `WindowsOverlayConfirmationTests.revokeAndResume`, `availabilityTransitions`; `WindowsSessionAssemblyTests.sessionAvailabilityFence` (also `startAndStop`: headless assembly). |
| LumiereWindowsTests | `WindowsAccessibilityBoundaryTests.revokedReader`; `WindowsRunInputFenceTests.verifyBoundaryRefuses`; `WindowsSessionBoundaryTests.suspendedThenRevokedGateCannotBeResumedIntoCapture`. |
| LumiereWindowsTests | `WindowsCaptureGateTests`: `suspendResumeRetiresOldTicketsForTheSameGeneration`, `openingWhileSuspendedIssuesNothingUntilResume`, `aSuspendResumeWhileRenderingDoesNotYieldTheOldPixels`. |
| LumiereWindowsTests | `WindowsTrainingAdmissionTests`: `unavailableAdmitsOnlyStop`, `availabilityIsOrthogonal`; `WindowsWakeAndPreListenTests`: `suspendLatchesWakeUntilExplicitActivation`, `windowsAudioInputSuspensionLatchRefusesStarts`. |
| LumiereWindowsTests | `WindowsWheelDistanceTests`: `boundedDistances`, `nonFinite`, `invalidAxisNeverReachesNativeDispatch`; `WindowsMinimizeShortcutTests`: `putsAway`, `startAndEndChords`, `authorizedWindowOnly`. |

A test can exercise a Swift actor, a fake input driver or a mocked provider and still leave a Win32, COM or physical device race untested. For runtime-only work without the GUI, check headless library assembly and synthetic fakes in the disposable environment. Do not use the CLI as a substitute to test whether GUI session-lock fencing works.

## 3. Manual Windows acceptance — all cases currently pending

Use two disposable windows A and B (including two windows of the same process), a locally served synthetic text field/button fixture with counters, and a fake provider with deterministic terminal/partial responses. Set a visible zero-action baseline before each case. Use the lab's own OS lock/reconnect actions, not a simulated callback alone. Requires separately approved lab execution; no action below is an instruction to operate the personal host. An observer checks the target application and action counters; the assistant's UI animation alone is not evidence.

| ID / focus | Scenario | PASS criterion |
|---|---|---|
| W01 / startup admission | Start the authorised GUI while session availability is unknown/locked; where supported, repeat with unavailable WTS registration in a controlled harness. Attempt text, voice and training admission. | No invocation/capture/input/provider request before positively known availability. Stop/quit remain accessible where the UI permits. Unlock alone does not create an assistant turn. |
| W02 / WTS lock and reconnect | In an explicit voice invocation, lock during listening, pre-listen, open-ahead and model wait; separately disconnect/reconnect a lab RDP session while a synthetic operation is staged. Repeat lock/unlock quickly. | No new admitted work while unavailable, pending microphone buffers/handover retired, capture stops, stale callbacks ignored, no automatic wake or reopening on unlock/reconnect. Only a new explicit activation starts again. Record actual observed microphone-open/closed evidence, not just overlay state. |
| W03 / pending question | Place a dummy irreversible action in confirmation. Lock between presentation and click, between physical approval and dispatch, and during a training admission; attempt an old approval after unlock. | The old question resolves denied/cancelled and cannot be revived. No newly injected action after the unavailable boundary is observed. A fresh request can produce a new question ID and requires its own approval. |
| W04 / UI Automation fence | Trigger a reviewed mock UIA set-value/focus/invoke while changing A to B, or lock after evaluation but before the native mutation. Move/close A or cover it with a sibling window; repeat with a secure-field fixture. | A stale window never authorises mutating B. Neither screenshot pixels nor native UIA calls from revoked observation evidence continue to be admitted. Focus failure does not fall back to a button click; secure context refuses according to existing policy. Record counter and refusal type; distinguish an already-issued native call from a new dispatch. |
| W05 / streaming completion | With the fake provider, emit a valid-looking action+done followed by length/content-filter error; repeat EOF without finished, explicit completion, missing/unknown reason, and tool-call without [DONE]. Exercise textual reply and guarded planner separately. | Cut/filtered/missing-finish planner attempts release no executable or successful terminal step in the guarded path; no automatic retry/fallback. An already streamed text preview may remain with an incomplete-response notice. Explicit success releases the planned steps to normal validation, not unconditional execution. Unknown terminal reasons must be recorded as unknown where supported; classic CLI collection rejects unknown or cut finish. Rich OpenAI-compatible tools require accepted reason plus [DONE]. |
| W06 / spoken PT-PT veto, Stop and correction | Using authorised local recognition or injected test transcripts, try “não envies a mensagem”, “não lhe envies o documento”, “não carregues no botão”, “não feches o separador”. During scroll say “não desças para baixo”, then separately “não, desce para baixo”. Try “podes parar”, “não faças isto”, and “fica por aqui”; compare “podes cancelar a reunião?”, “escreve não envies isto” and content after a dictation/search verb. Include partial and final transcripts. | Leading explicit veto never reaches planner or action. Stop ends the intended running request; negated scrolling stops instead of reversing. Punctuated correction and literal dictation are distinct. A named external task is not accidentally swallowed by the newly added exact withdrawal rule, and withdrawal cannot authorise a pending action. If no real local recogniser is available, mark actual voice quality and accent untested. |
| W07 / paid control and physical confirmation | Use only a dummy “Seguir — 2 EUR/mês” or “Subscrever” button inside a synthetic monthly-pricing dialog, and a free “Seguir” control with follower count. Compare click, UIA invocation, Return/Space on focused destructive/commit controls and typing over a button coordinate. Try synthetic voice assent and old remembered preference. | Paid follow and unfounded/risky keyboard activation cannot silently skip fresh physical confirmation or remember the decision; reject/expire leaves counters unchanged. Coordinate typing does not activate a button. Ordinary free follow or safe edit retains the existing policy; a follower count alone is not a charge. Never test with an actual subscription or payment. |
| W08 / secret handling | Use invented non-credential markers in a fake secret field, with “palavra-passe:” followed by a dummy multiword value. Test long input, visible confirmation, speech and diagnostic output; verify ordinary non-secret fields still read normally. | The classified secret is masked before clipping the displayed confirmation string. No dummy secret value is spoken or shown in the confirmation. Inspect authorised redacted evidence without retaining the marker value; do not infer all arbitrary, unlabelled secrets are detected. |
| W09 / shortcuts | On a harmless long dummy document, use Ctrl+Home/End through the Windows planner and compare direct canonical Cmd+Up/Down; test Ctrl+M/H, shifted variants, and harmless confirmation text for Alt+F4/F11 without applying destructive changes. | Canonical start/end and actual native chord agree; ordinary Ctrl+M/H and other non-mapped chords are not rewritten. Confirmation labels describe actual Windows keys (Ctrl, Alt, Shift, Ctrl+Home/End, Alt+F4/F11). Nothing grants confirmation solely because its label is correct. |
| W10 / scroll and minimise | Scroll the synthetic long document both ways, at one and repeated steps, checking direction and distance at different display scales; run the non-finite fixture only via unit/dispatch tests. Request “minimiza esta janela” for window A, then test switched foreground, moved window, same-PID sibling B, taskbar/desktop and the assistant's own window. | Expected page direction, bounded delta bursts, no movement on rejected non-finite inputs. Minimise only the exact verified live foreground HWND; on changed PID/token/frame or inappropriate class/owner, refuse. The owned assistant window and taskbars are never targets. No app-wide hide, global keyboard fallback, or minimisation of B instead of A. A successful asynchronous request still needs visual confirmation that the window actually minimised. |
| W11 / system clock | In the disposable OS, keep time unchanged; compare user short-time 24h/12h formats and PT-PT versus en-US preferred locale. | The spoken local time respects the Windows short-time hour cycle where available, then language fallback; time question need not call a model. Invalid formats fall back rather than failing. |
| W12 / headless and recovery | Run only the authorised library/fake harness first, with no GUI app on the personal host. Test unavailable assembly entry points, then exercise GUI runtime recovery from no provider/configuration, a fresh explicit request and normal Stop/exit in the disposable environment. Record classic CLI vs GUI/hosted-runtime separately. | Clean teardown, no real microphone/account access by the headless harness, no old task after recovery, understandable error rather than crash. A headless pass does not certify GUI native WTS, audio, UIA or live voice. |

## 4. Residual risk and reporting

- GUI and hosted runtime WTS admission, overlay revocation, Swift generation and native input fences must be separately demonstrated. The classic/headless CLI is not equivalently protected by GUI WTS notifications. Do not claim that a Windows lock instantaneously cancels a call already handed to the OS; the meaningful boundary is rejection of new/stale dispatch after revocation and no automatic restart.
- A native `ShowWindowAsync` acceptance is a dispatch result, not proof of completed minimisation. It targets one evidence-matched visible window only; it cannot atomically lock the entire desktop against all changes. The absence of test-only evidence is a reason to refuse.
- The GUI guarded planner defers executable steps until the completion event, trading a small delay for non-execution of known incomplete plans. Neither the text stream nor the library can retrospectively undo an external effect already applied; an unknown reason is not equivalent to a proven successful finish. Provider-specific terminal mappings require independent fixture coverage; avoid asserting live support until separately authorised.
- The added PT-PT phrases are deliberately narrow. Real recogniser segmentation, accents, background speech, punctuation and multi-command interpretation remain variable. Local privacy, STT/voice quality, microphone suspension and accessibility coverage require real Windows validation. Do not weaken existing approval rules to make a demonstration work.
- Credential masking and subscription detection use local context/patterns, not universal knowledge of every interface or secret. Unsupported/ambiguous controls remain governed by the existing safety gate and require manual review; no real charge is necessary to validate the dummy control.
- There is no release signing, packaging, installer-upgrade or distribution acceptance in this round. The existing unsigned development packaging remains separate. Do not enable a workflow, publish a release or change repository visibility because this guide exists.

For each case, record: revision; case ID or test identifier; environment; expected behaviour; observation and counters; PASS / FAIL / BLOCKED / NOT RUN; redacted evidence reference; any follow-up or remaining risk. Do not aggregate synthetic, parse and physical cases into one percentage. Require a reproducible build and complete documented regression before claiming a Windows candidate; unresolved safety-related manual cases must remain open and block stable distribution.
