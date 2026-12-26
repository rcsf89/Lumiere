# Outstanding tests

**All runtime tests below are pending. Do not start them without Rui's authorisation after the Phase A review.** Permission to develop and save code is not permission to run the project.

## Post-Round 3 candidate: verification order

The archived Antigravity Round 3 build and green unit run apply to the **pre-change** baseline (`776aa40` plus its preserved patch): 4,193 passed, 0 failed, 18 skipped. Do not copy those results onto the candidate described in the [change history](alteracoes.md).

1. **Identify and build the exact candidate.** Before running the separately authorised QA job, record HEAD, tracked changes and the new/untracked source and fixture files, without staging them. Build the Windows targets and tests in the existing QA location. Record toolchain, command, exit code, logs, branch and patch identity. Do not publish, sync or modify the original checkout.
2. **Targeted offline tests first, then the whole SwiftPM suite.** Exercise local speech selection/preflight and fail-closed model checks; hold/release, focus loss and cancellation without recording; signed update notices and consent; marked late, repeated and unmarked voice events; old scrolling veto tickets and window changes; read-only guide ambiguity/deadline; synthetic pointing and PT-PT scroll status. Run the existing native regression harnesses as applicable. Report passed, failed **and skipped** per run; type-checks and static assertions are not executed test cases.
3. **Prove user intent and outcome independently.** Use the [visual/checkbox protocol](WINDOWS-SYNTHETIC-VISION-EFFECT-QA.md). Run `vision-qa fixtures|demo|score` on synthetic data; check denominator, median, worst, missing and out-of-bounds replies. Check duplicate/foreign IDs and unexpected fields are rejected. Only in a separately authorised desktop session use the dummy target: homonyms, moving targets, delayed receipt, pre-existing state and negative case. Require zero wrong clicks and false successes, with positive coverage and abstentions reported separately.
4. **Update and replay failure paths.** Confirm the unconfigured System card never reports a network check. An unsigned/invalid manifest, stale detail receipt, changed candidate, busy/unknown activity, timeout or replayed token must not start a transfer. Closing the review burns unused approval. Do not configure a public feed, install anything or authorise remote I/O for this run. Check voice callbacks after Stop/lock/restart cannot route or execute; visual rereading is not spoken replay. Verify a veto cannot cross the task/window boundary.
5. **Windows accessibility and speech on real hardware require separate consent.** Verify a blocked provider leaves Stop responsive, rejects new reads rather than adding workers, and never highlights/clamps onto the wrong target; verify monitor scaling and focus in the read-only guide. Validate matching physical press/release, no recording after cancellation or normal release, draft-only behaviour, an independently qualified local PT-PT model, microphone device selection and no cloud/PT-BR fallback. Leave hold-to-talk capture disabled and mark TTS replay, signed release feed and real installer validation pending where prerequisites are absent.
6. **Keep the evidence, not the binaries.** Preserve report, logs, changed-file manifest and hashes. If authorised to clean up, remove only disposable binaries produced by this run after verifying their resolved paths; leave baseline reports, source, installs and unrelated files untouched.

## 26/12/2026, 02:35 UTC - Candidate corrections after the Antigravity regression run

Six review agents addressed the nine failing suites in the existing QA copy only (`776aa40`, including the two uncommitted Antigravity macro fixes below). The last observed result remains **4,209 tests: 4,178 passed, 13 failed (18 issues in 9 suites), 18 skipped**. Twelve of the failing test cases have candidate corrections to expectations, fixtures or test boundaries; the remaining configuration sharing violation has diagnostic instrumentation, not a confirmed fix. No build or suite was run in this correction round; new regression declarations are unexecuted. The original source candidate and GitHub remain unchanged.

- [ ] `SafetyVectorTests` (`SG-028`): confirm protected Return-as-send continues to require physical confirmation, disallows voice confirmation and remains high risk. The vector and its documentation now reflect the existing stricter policy; do not weaken that policy to satisfy a test.
- [ ] `WindowsSapiPortugalPreferenceTests`, `WakePhraseDetectorTests`, `TranscriptDebugLogTests`: verify the synthetic in-memory preference reader distinguishes absent, automatic, unavailable and malformed selections without reading real settings; the `Lum`/`Lumi` partials remain pending and a final cut name does not wake; the PT-PT transcript example has 19 characters (20 UTF-8 bytes), and logging remains off by default, escaped and credential-redacted when explicitly enabled.
- [ ] `AgentTestKeysTests` (five previously failing cases): repeat with an isolated synthetic profile root and real file metadata/ownership checks; verify rejection of outside-profile, wrong-owner and unsafe files, and no secret leakage or mutation of the base store. Do not relax production path or ownership requirements or access personal credentials.
- [ ] `ChatGPTSubscriptionGeneratorTests`: an explicit output-token limit is `cutResponse`; EOF, missing or unrecognised reasons are `incompleteResponse`. Partial text may be delivered, but none of these streams may emit `.finished`.
- [ ] `TurnCompletionPresentationTests` and `TextModelRetryLoopTests`: a typed request with a new ticket and no action must report `.incomplete`, never reuse the previous request's evidence. Repeat both timeout boundaries: an uncommitted provider line performs no action and may make one fresh retry; a timeout after an admitted coordinator step must not retry or repeat that action.
- [ ] `ClaudeCodeSubscriptionConfigurationTests`: root cause of `Win32Error(code: 32)` is **not established**. Repeat the secure configuration round trip and collect the sanitised write phase and error code if it fails. A new injected-failure regression checks that publish and final permission failures remain distinct, propagate unchanged and never become a false success or retry. Keep atomic publication, ownership and permission checks intact; do not log paths, configuration bytes or credentials.
- [ ] Rebuild the test target with the same verified isolated toolchain in the existing QA context, rerun all nine affected suites, then run the full suite (including every added regression). Capture the exact candidate diff/identity, commands, actual counts, failures/skips, elapsed time and exit codes; compare with the baseline below. A green run is required before integration into the original candidate. Preserve the existing logs and report; if authorised to clean generated binaries, remove only those from this QA run. No app, installer, microphone or real providers are authorised by this correction round.

## Airspace-inspired Windows round (26/12/2026)

- [x] **Isolated Windows build and SwiftPM suite run on `776aa40` (26/12/2026, two rounds, no app/installer/microphone launched):**
  - Environment: isolated Swift `6.4.4` (`x86_64-unknown-windows-msvc`, `+assertions`; `%LOCALAPPDATA%\Programs\Swift` is missing `swift.exe`/`swiftc.exe`), MSVC `19.44.35230` (`cl` / `link` / `dumpbin` `14.44.35230.0`), Windows SDK `10.0.26100.0`, PowerShell `5.1.26100.10248`. `Inno Setup 6` (`ISCC.exe`) was absent; Hyper-V `Get-VM` was denied for the non-admin account.
  - Round 1 (unmodified `776aa40`): `swift package dump-package` exit `0` (`12.19 s`, 16 targets, 0 external deps, 7 products). `swift build --build-system native --build-tests -j 4` did **not** stall (passed prior `[22/119] audio.cpp` point) and linked all 3 product executables, but exited `1` (`196.69 s`) on 10 Swift `6.4.4` `#require`/`#expect` macro errors calling `mutating` methods on immutable `$0` (`Tests/LumiereWindowsTests/WindowsAutoUpdateTests.swift:66` and `Tests/LumiereWindowsTests/WindowsOverlayAndSessionTests.swift:32-39,41`).
  - Offline PowerShell/C++ checks: **19/19** `scripts/tests/*.Tests.ps1` exited `0` (~14 s total); standalone synthetic `scripts/tests/windows-microphone-check.cpp` compiled/ran cleanly (`exit 0`, 0 warnings/errors, `3348 ms`).
  - Round 2 (QA-copy-only fix binding those `mutating` calls to local `let` values): `swift build --build-system native --build-tests -j 4` exited `0` (`233.96 s`, `Build complete! (230.36s)`). `swift test --build-system native --skip-build` ran **4,209 tests in 543 suites**: **4,178 passed, 13 failed (18 issues in 9 suites), 18 skipped** (`exit 1`, `139.34 s`). Targeted Airspace regressions passed (`WindowsAutoUpdateTests`, correction/stop/journal/drag/session suites), except `TurnCompletionPresentationTests.swift:48`.
  - Failing suites to investigate (13 tests / 18 issues): `SafetyVectorTests.swift:45,51` (`SG-028`, 2), `WindowsSapiPortugalPreferenceTests.swift:16` (1), `WakePhraseDetectorTests.swift:108,109` (2), `AgentTestKeysTests.swift:67,150,170,256,275` (5; 4 likely from isolated temp/profile dir), `ClaudeCodeSubscriptionConfigurationTests.swift:161` (`Win32Error(code: 32)`, 1), `TranscriptDebugLogTests.swift:58` (1), `TurnCompletionPresentationTests.swift:48` (1), `ChatGPTSubscriptionGeneratorTests.swift:156` (1), `TextModelRetryLoopTests.swift:110,112,114,116` (4).
  - Generated disposable binaries (`.exe`/`.xctest`) were removed after preserving the report, logs, patch, and SHA-256 hashes. Source repo `Lumiere-Upstream-20261225-e26d6d3` remains unmodified.
- [ ] Upstream the 2 test-file macro fixes (`WindowsAutoUpdateTests.swift:66`, `WindowsOverlayAndSessionTests.swift:32-41`) and investigate/fix the 13 failing SwiftPM tests above (starting with `TurnCompletionPresentationTests.swift:48`, `SafetyVectorTests.swift` `SG-028`, `TextModelRetryLoopTests.swift`, and `ChatGPTSubscriptionGeneratorTests.swift`).
- [ ] Follow the [consolidated implementation record and next QA gates](WINDOWS-QA-ROUND-2026-12-26-AIRSPACE.md). Repair `%LOCALAPPDATA%\Programs\Swift` (or parametrize the verified isolated toolchain), independently verify an unsigned local QA package (requires Inno Setup 6) and, with separate permission, test its staging and clean installed executable (`--qa-self-test`) in an offline disposable VM.
- [ ] Validate physical microphone selection/test and Stop/revocation, typed progress and the voice path's deliberately suppressed generic completion pulse, pointer/drag on mixed-DPI displays with focus loss, and Settings lock/close/reentrancy and accessibility (Narrator, keyboard, contrast, reduced motion). Do not run these with personal data or hardware without separate permission.
- [ ] Keep hold-to-talk, real update notification/downloader integration and optional last-response replay unavailable until separately implemented and verified. Do not equate synthetic results with runtime acceptance or publish this candidate.

## Reliability round (25/12/2026, 19:04–19:19 UTC)

- [ ] Use the [consolidated round record](WINDOWS-QA-ROUND-2026-12-25-1904.md) for all 13 changes, per-change verification evidence, the eight pending repository regressions, and the ordered real acceptance cases. First authorise a clean QA environment and resolve the toolchain gate; the first real application check after offline gates is the explicit typed request in a local-only, no-model profile. Do not start the VM or run the application without separate approval.

## Latest compile-only QA attempt (25/12/2026)

- Minimal Swift control and the pinned `269dd4f` manifest passed (16 targets, zero package dependencies), but compilation was interrupted after `[22/119] Compiling CWinNative audio.cpp` (exit `-1`). The cause remains undetermined; no tests or application were run. [QA record](WINDOWS-QA-2026-12-25-269dd4f.md).
- [ ] Diagnose the incomplete build in an authorized QA environment without changing security protections. Complete compilation of production and test targets before separately authorized regression execution. Earlier successful builds and manifest validation do not close this gate.

## Security gate and test environment

- [ ] Review changes and dependencies of the pinned revision; confirm CI remains disabled and the build does not execute unreviewed scripts.
- [ ] Obtain approval for an isolated build/run. Use disposable Windows 11 x64, a standard account with no personal files, accounts, history or credentials, controlled networking, dummy data and simulated providers.
- [ ] Build and run Core, Runtime, Providers, Platform and Windows suites and packaging checks. Record command, revision, results and exclusions; do not infer results from code.
- [ ] First launch without a model, provider network or history access. Verify explicit consent, revocation without repopulating the index, and no inherited keys/settings from another application.

## Security, scope and stability

- [ ] Test a safe Notepad action, delete/install confirmation with dummy targets, keyboard refusal, expiry, stopping mid-operation and protection against instructions displayed on screen.
- [ ] Select a specific window using two windows of the same browser, similar titles, two DPI scales and negative monitor origins. Close/move a window and disconnect a display; no fallback to another capture target. Verify masking does not expose dummy secrets; capture scope is not a complete action sandbox.
- [ ] Test provider schemes/hosts/ports, redirects, proxy and capture V2. Check actual traffic with dummy data. No transmission without explicit consent.
- [ ] Check language/provider selection, conflicting shortcuts, card positioning on the right monitor, Narrator, keyboard and recovery from audio-device loss.

## Speech and local models

- [ ] Test written and spoken PT-PT: “muda para o próximo separador”, “abre o Explorador de Ficheiros”, “pára”, with different accents. Verify TTS in the selected language and the message shown if no PT-PT voice exists. Never silently switch to PT-BR.
- [ ] Test Ollama and LM Studio on loopback with an installed model. Verify text, missing-model behaviour, server failure without cloud fallback, HTTP without keys, blocked redirects and images only with vision enabled. Block Internet egress for app and engine to check end-to-end privacy. Do not start Rui's servers without authorisation.
- [ ] Validate future local transcription, latency, false activations and interruptions during speech. Local STT was not yet implemented for the fully offline requirement at this stage.

## Packaging and distribution

- [ ] Check staging paths, junctions/collisions, unknown/missing DLLs, header validation, SHA-256 inventory and absence of unexpected downloads.
- [ ] Install/uninstall on clean Windows 11 x64 without a toolchain or administrator rights. No writes/deletions of startup entries; check refusal of existing destinations and in-place updates and isolation of credentials. [Update and recovery](qa-recuperacao-atualizacao.md) require separate validation. Confirm Authenticode signing before distribution.
- [ ] Extended QA session, network/device failures, recovery, CPU/memory, stability and compatible Windows testing. ARM64 and Windows 10 need separate testing and are unconfirmed.

## Additional capsule review (23/12)

- [ ] Prepare and verify isolation and a recovery point per [Hyper-V](qa-hyperv-provisionamento.md) or alternatively [VMware](qa-vmware-provisionamento.md). Do not create the VM or run the project without specific approval.
- [ ] Visually inspect the [capsule](interface-ilha-dinamica.md), transparency on light/dark backgrounds, reduced motion, high contrast and 100/150/200% scales. Listening animates only the waves and only while the microphone is open. Check silence, speech, local speech unavailability and typed input.
- [ ] Test confirmations with delayed timers, compositor failure, monitor loss and attempted approval by injected input. The source reported by Windows does not universally guarantee human presence; test a physical keyboard and Narrator. **Gate before real actions:** validate the new C helper's input-passthrough contract, including refusals, unavailability and queued confirmations. Do not assume all dispatches refuse passthrough while the card is active without testing.
- [ ] Test session-end cycles, a new request during interruption of an old one, concurrent UI/voice and stopping during a drag. Refusal or loss of focus is not success; do not replay a command that lost scope. Test only with dummy accounts, windows and data.
- [ ] Confirm tree and image come from the same window, with complete masks and a valid generation before sending; simulate focus change and restart. Also check the classic CLI with and without PID after the next-stage fix; no personal data.
- [ ] Install only a reviewed and approved local recogniser; beforehand verify that local mode stays in text input without opening the microphone. Validate real PT-PT and safety messages without BR or cloud fallback. The tests written in this revision were not executed.

## Additional validation stage (23/12)

- [ ] Check the classic CLI with and without PID, window changes, incomplete coverage, protected fields and refusal of whole-monitor capture in agent mode. Separately test only explicitly requested local diagnostic capture. Also verify loopback CLI refuses proxies, redirects, keys and model changes; check local server networking separately.
- [ ] Test the native gate: pending/queued confirmation, timeout, unexpected host absence, explicit refusal and concurrent shutdown. Check no replanning or dispatch after refusal and release an already pressed mouse button without new actions.
- [ ] Native confirmation view: Tab/Shift+Tab, Narrator reading, physical keyboard, refusal, Esc and timeout; attempt approval via UIA/BM_CLICK/ordinary SendInput and check capture exclusion. Do not treat hardware origin as universal proof of consent.
- [ ] Without a speech model, confirm text mode and no microphone opening. Only after approving, obtaining and verifying artefacts, test Whisper with dummy PT-PT corpus, cancellation and latency. No default Whisper model exists.
- [ ] Training mode: confirm 0 real actions, no screen, model, voice or network. Optional bounded-size local synthetic file; reject forbidden paths. Summary contains only aggregate metrics. Verify it does not mark a command complete just because dispatch returned.
- [ ] Verify two clean-source builds at the specified SHA, pinned official dependencies and independent hashes for manifest/installer/stage. Authenticode signing and publisher identity only after validation and approval. See [provenance](qa-build-proveniencia.md).

## Graphical training, installed speech and recovery

- [ ] Open the graphical demo immediately after starting without real configuration. Confirm it does not read the vault, open the microphone, control the screen or contact a model. During a real task, Esc/Stop and confirmation stay independent; reject training without stealing focus. Test late nonce and expiry.
- [ ] Enumerate installed PT-PT voices without playing audio. Choose an exact ID, change language, save/reopen and simulate removal of that voice. Check explicit local/remote selection, fail-closed behaviour and no PT-BR fallback. PT-PT quality requires samples and real evaluation. The Whisper candidate remains disabled.
- [ ] Confirm each request and primitive uses the approved window. For explicit navigation, test moving to another app and an unknown result. Change focus or size during an action and hide/close the window; confirm safe refusal without unexpected replanning.
- [ ] Revoke vision and change provider/language during observation or response; discard stale cache, keys and results. Test concurrency and text-only models. Pause a provider test during key lookup, save local mode and confirm no new send or stale response. Observe traffic; do not assume transmitted data can be retrieved.
- [ ] Install only to the empty dedicated QA destination. Reject reparse points/existing destinations, simulate uninstall and test cleanup without affecting startup entries or unrelated data. Never use real data. [Recovery](qa-recuperacao-atualizacao.md).

## Personalisation, training and G1 preparation

- [ ] Switch among the three glass levels and restart; check preference retention, high contrast, reduced motion, opaque confirmation and an unmoving star while listening.
- [ ] Open all three dummy training scenarios. Confirm 0 real actions in GUI and CLI. New requests invalidate old previews; selection must not accept arbitrary commands or paths.
- [ ] Check Whisper remains unavailable without an approved manifest, weights and SDK. Provision only after reviewing licences, hashes and exact artefact. Test manifest failures and cancellation without opening the microphone if not ready.
- [ ] Revoke the remote provider during preparation or subprocess execution and confirm no prewarming or late launches. Do not assume guarantees for descendants or already accepted bytes; observe networking in an isolated VM.
- [ ] Test refusal of unverified reversal through commands, shortcuts and UIA controls. Do not promise to undo applied effects. Review of a future inverse adapter requires verifiable identity, generation and post-action state.
- [ ] Complete independent pinning and run only authorised G1 preflight, without downloading or building. Obtain separate approval for the first build and resolve Python compatibility. [G1](qa-g1-primeira-compilacao.md).

### First VM regression (4974633)

- Windows target build: completed in the VM in 376 s. Initial packaging rejected duplicate versions of MSVCP140.dll. Verify the corrected test installation and payload hashes. The selected CRT must be Microsoft x64 v14, consistent and no older than the Swift requirement. Unknown DLLs or non-CRT mismatches still cause failure.
- Opening the input box with Ctrl+Alt+Space: confirmed by Rui. Test field click, keyboard, Enter, Escape, return of focus to the previous app and no typing into another window. Test original/dense/opaque glass, high contrast and DPI.
- As of this date no real model/task or runtime security test has been validated.

## Round C/D/E: later validation (suspended by Rui)

- [ ] Build the integrated revision with the SDK including C++/WinRT and obtain actual suite results. Confirm earlier QA3 demonstrated only text with Go, without automated regression execution.
- [ ] Check modern speech and PT-PT SAPI, absence/removal of the chosen voice, virtual device, cancellation, no fallback and errors without text loss. Whisper only after artefact approval and inclusion, with PT-PT corpus, silence/noise/echo conditions and interruptions. No proof of AEC.
- [ ] Verify the box, real glass, IME, keyboard, shortcuts, animations and model lists against the approved appearance, including invalidation of late responses, key indicator and use without repeated setup.
- [ ] Validate Go with an authorised test key without using API balance; test missing model/configuration, useful errors and no fallback. Test Ollama/LM Studio with real loopback models and blocking of proxies/redirects. Separate vision opt-in and in-flight revocation; blocking images is not blocking all accessibility context.
- [ ] Test real menus/tabs with refusal, ambiguity, lost focus and uncertain selection. Complete missing Mac adapters only with proven scope. Validate all remaining native controls, accessibility and security.
- [ ] Produce the package with PE parser, dependencies, manifests/hashes and shortcuts; validate install/uninstall/recovery on clean Windows. Sign before distribution. This revision is not a validated candidate.

**Do not begin this list until expressly instructed by Rui.** The VM has full network access by previous choice. Privacy tests require appropriate isolation and must not use existing personal keys or data.

## Syntax-only update (25/12/2026, 16:33 UTC)
- [x] Parse 90/90 added or modified Swift source files at `e3bdbc4` relative to `655be52`, including Package.swift, using the isolated verified Swift 6.4.4 frontend. All exit 0; no diagnostics.
- [ ] Complete type checking, native compilation, linking and the authorized regression suite in a suitable isolated QA environment. Syntax analysis does not prove any of these.
