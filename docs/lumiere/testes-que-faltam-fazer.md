# Outstanding tests

**All runtime tests below are pending. Do not start them without Rui's authorisation after the Phase A review.** Permission to develop and save code is not permission to run the project.

## Airspace-inspired Windows round (26/12/2026)

- [ ] Follow the [consolidated implementation record and next QA gates](WINDOWS-QA-ROUND-2026-12-26-AIRSPACE.md). First complete the exact-revision build and full suites, including the new Swift regressions; then independently verify the unsigned local QA package and, with separate permission, test its staging and clean installed executable in an offline disposable VM.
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
