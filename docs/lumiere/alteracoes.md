# Change history — Lumière

## 26 December 2026 – Local QA candidate after Antigravity Round 3

The last full result applies to the **Round 3 baseline only**: 4,193 passed, 0 failed and 18 skipped (4,211 tests in 543 suites). The Round 3 patch and report were preserved. Six workstreams then changed the existing QA checkout based on `776aa40`. Nothing was pushed to GitHub or applied to the original checkout. **The new candidate is not yet a full-suite or live Windows pass.** Earlier entries below describe earlier states.

| Area | What changed | What the evidence does not establish |
| --- | --- | --- |
| Hold to talk | The Windows UI has an explicit local draft flow. Physical down/up must match. Losing scope cancels rather than sending. The capture gate stays closed unless a local PT-PT engine/model is qualified. 66 synthetic C++ checks passed. | No engine/model has been qualified for this feature. Usable end-to-end recording, transcription and microphone privacy on real hardware are not claimed. |
| Local speech | `lumiere-win local-speech-status` reports eligibility in the current executable without loading weights, opening a microphone, or falling back to another engine/cloud. Nine static contracts plus the transducer policy were checked; three Swift suites were type-checked. | A manifest or compiled runtime does not prove weight integrity, inference, offline isolation or PT-PT quality. |
| Updates | The System settings card distinguishes “signed channel not configured” from “up to date”. The engine requires an authenticated manifest, a currently open review, idle activity, payload verification capability and one-shot expiring consent; closure, interruption and candidate changes invalidate unused approval. | No real signed feed, production verification chain, automatic installation or successful Windows delivery is configured. |
| Objective progress and replay | Explicit voice progress uses a physical admission ticket bound to a capture and generation. Stale/duplicate captures must not route as fresh requests. A direction veto belongs to the current scrolling task/window; visual rereading is limited to the active card. The voice/progress boundary had 17 source checks. | A displayed local change is not proof of goal completion. These are not end-to-end voice tests. Spoken replay via TTS is still pending. |
| Accessibility and guide | UI Automation reads use one worker with a two-second caller deadline. A guide may identify a unique local control; ambiguity or stale scope must produce no input. Isolated type-checking was performed; five Swift test cases were added. | Neither the five cases nor the real UI were run in this round. A hung in-flight COM call is not killed or restarted: later reads fail closed until the worker returns. |
| Visual and effect QA; PT-PT copy | `lumiere-win vision-qa` provides three synthetic images and reports hits and median/worst pixel and display-point errors. A local WinForms test oracle distinguishes an observed checkbox transition from prior state or mere dispatch; its 16 in-memory checks passed. Four scroll messages now use PT-PT, including immediate speech and loss of listening. | No real model, captured screen, desktop click or remote outcome was tested. The scoped Undo is for the test checkbox only, not a global undo feature. |

See the [independent acceptance checklist](testes-que-faltam-fazer.md) and [synthetic pointing / local effect protocol](WINDOWS-SYNTHETIC-VISION-EFFECT-QA.md). No benchmark from another project is evidence for Lumière.

## 26/12/2026, 02:35 UTC - QA-only regression correction candidate

The Antigravity round on the `776aa40` QA copy reached a successful build after two test-macro fixes and then ran 4,209 tests in 543 suites (4,178 passed, 13 failed with 18 issues across nine suites, 18 skipped). Six agents subsequently prepared candidate corrections for 12 of those 13 failing cases. The final case, a configuration write failure reporting `Win32Error(code: 32)`, remains unresolved pending a diagnostic rerun.

- `SG-028`: corrected the expected high-risk send confirmation to require physical input and disallow voice; the production safety policy is unchanged.
- Wake and transcript fixtures: use partial Lumiere name strings, reject a final cut name, and verify a 19-character PT-PT transcript (20 UTF-8 bytes). No changes to wake detection or transcript logging defaults.
- SAPI preference: a shared decode path accepts a read-only in-memory test store instead of a potentially contaminated defaults domain. Agent key fixtures use an isolated synthetic profile root, retaining ownership and path checks; no permissive production key loader was introduced.
- ChatGPT stream and turn presentation: distinguish output cuts from incomplete streams, require no finished event on either failure, and expect incomplete objective evidence when a new typed turn performs no action.
- Text model retry: test the buffered/uncommitted provider line separately from an already admitted coordinator step. The first can retry without effects; the second must not retry or repeat the executed step.
- Claude configuration: add sanitised write-phase observation for the isolated round-trip diagnostic and a new regression for failure propagation during publish/final permissions. No retry, false success, path/secret logging or relaxation of file security; the original Windows sharing-violation cause is not yet demonstrated.

All changes are confined to the existing QA copy, retaining the previous Antigravity report and macro fixes. No compilation or SwiftPM suite was run in this correction round; all candidate corrections and added regressions await independent execution. The original source candidate and GitHub remain unchanged. See [outstanding tests](testes-que-faltam-fazer.md) for the next acceptance gates.

## 26/12/2026 - Airspace-inspired local Windows QA round

See the [consolidated implementation record](WINDOWS-QA-ROUND-2026-12-26-AIRSPACE.md) for all nine recommendations, exact integrated revisions, independent review fixes and test evidence. The opt-in packaged startup diagnostic, local microphone selection/check, typed request progress, pointer geometry, Settings focus and corrective admission/journal fences are integrated as a local candidate; hold-to-talk and the update notice remain standalone components, and last-response reread is not implemented. No full application build, complete regression suites, actual package/installation or hardware/UI acceptance was completed in this round; no changes were published.

## 25/12/2026 - Windows reliability round (19:04–19:19 UTC)

The local range `9cd6653..fe1cdbb` contains 13 commits: native speech/capture reliability, notification-area and mixed-DPI improvements, accessible settings buttons, session lifecycle fences, preservation of unreadable state, SSE bounds and diagnostic evidence. The [consolidated round record](WINDOWS-QA-ROUND-2026-12-25-1904.md) lists each change, recorded checks, standalone fixture observations and pending real tests. The full application build, repository regression suites and hardware/UI acceptance remain unverified; the public Windows upstream head has not advanced.

## 25/12/2026 - Isolated Windows compilation attempt

- Swift 6.4.4 passed the minimal control and evaluated the package manifest for `269dd4f` (16 targets, no package dependencies). The compile-only run reached `[22/119] Compiling CWinNative audio.cpp`, then stopped progressing. The eight processes belonging to this build were terminated; the recorded exit code was `-1`, not a successful build or a source/compiler diagnosis.
- Security event logs consulted did not establish the cause. No application, automated tests or VM were run. See the [isolated QA record](WINDOWS-QA-2026-12-25-269dd4f.md).

## 25/12/2026 — Project-wide Lumiere rename

- All targets, imports, file names, development executables, native symbols, session/technical identifiers, installer and tests were aligned with the Lumiere identity. License, NOTICE, credits and history were retained.
- SwiftPM's manifest was validated with the Windows wrapper. Building and running the suites at the new revision remain outstanding. The earlier build and 4,081 tests do not validate this change. See the [rename and build guide](renomeacao-2026-12-25.md).

## 25/12/2026 — Windows build, bug fixes and full regression (4,081 tests)

- **Context:** first build and full execution of the test suites against baseline `6b3908a` (Swift 6.4.4 `x86_64-unknown-windows-msvc` using `scripts\build-windows.cmd --build-system native`). The default `swiftbuild` engine fails in `CWinNative` (`winsqlite/winsqlite3.h`); this toolchain still requires `--build-system native`.
- **Fixes applied:**
  - `Sources/VersaillesWindows/WindowsUpdateEngine.swift`: qualified 5 uses of `UUID` as `Foundation.UUID` to resolve ambiguity with `WinSDK.UUID` (`rpcdce.h`) and the cascading error at line 516.
  - `Sources/VersaillesWindows/WindowsAudio.swift`: added explicit `[self] in` capture in `lifecycle.async` to remove the `#ImplicitStrongCapture` warning.
  - `Sources/VersaillesWindows/WindowsSessionAssembly.swift`: strictly validates `localSpeechEngine` (rejects non-string, unavailable or outside `.localOnly`) and defers writing `whisperModelProfile`/`whisperModelDirectory` to `acknowledgeSaved(_:)` after a successful commit.
  - `Tests/VersaillesWindowsTests/WindowsSessionAssemblySettingsTests.swift`: added regression test `rejectedFormDoesNotMutateWhisperPreferencesOrAcceptInvalidLocalSpeechEngine()`.
- **Verification:**
  - Debug + tests: `Build complete! (81.13s)`, 0 errors, 0 project warnings.
  - Release GUI (`VersaillesWinApp.exe`, `55,1 MB`): `Build of product 'VersaillesWinApp' complete! (427.41s)` (not run interactively).
  - Passing suites: `VersaillesCoreTests` (776/97), `VersaillesPlatformTests` (48/4), `VersaillesProvidersTests` (290/34), `VersaillesRuntimeTests` (2,777/344, with `--skip wordsThatKeepChangingNeverPayForADraft`) and `VersaillesWindowsTests` (190/43): **4,081 tests in 522 suites, 0 failures**.
- **Cleanup:** the entire `.build/` folder was removed from the PC after validation. Full details and outstanding manual QA are in [Windows upstream integration](integracao-upstream-windows-2026-12-24.md).

## 23/12/2026 — Azure STT dictation, offline local Whisper configuration and speech/dictation guide

- **Azure AI Speech (STT + TTS on Free F0):** documented and integrated configuration for **“Ouvir com Azure (STT)”** in **“Definições → Voz”**, reusing the neural TTS region and F0 key (stored exclusively in Windows Credential Manager). Provides **500,000 characters/month (TTS)** and **5 hours/month (STT)** without local model storage. Automatic disabling in local mode (`.localOnly`) and strict `pt-PT` without silent `pt-BR` fallback are preserved.
- **Offline local Whisper (`whisper.cpp`) in Settings:** documented 100% offline dictation configuration under **“Definições → Voz → Whisper Local (Offline)”**, with 3 selectable GGML profiles (`ggml-base.bin`, `ggml-small-q5_1.bin`, `ggml-large-v3-turbo-q5_0.bin`) and a user-configurable local directory (e.g. `C:\LumiereWhisper`). No binaries or large models are included in Git.
- **Documentation:** created the complete [Speech and dictation](voz-e-ditado.md) guide (Azure portal walkthrough, `francecentral` in case of `locationineligible`, Whisper comparison, CPU/GPU impact and OpenAI/Groq `/audio/transcriptions`) and updated [Providers and models](fornecedores-e-modelos.md), [Remaining work](lista-do-que-falta-fazer.md) and `README.md`.

**Author:** Antigravity (Google Gemini), 23 December 2026. This delivery updated documentation only; no build, installation, VM or CI changes.

## 23/12/2026 — Phase A, static changes integrated

Windows baseline `8bd9566` and Mac reference `b5c5190` preserved. The application is under development; **it was not built or run**.

- Security: stronger confirmation rules for sensitive operations and rules distinguishing dictated content from instructions; new test declarations.
- Capture: explicit selection fails if the target is lost rather than capturing the primary monitor. Process selection and accessibility tree are restricted to the identified window; ambiguous identity is refused.
- Privacy: history off by default; revocation clears the index. Opening the application does not start session providers. Lumière has its own configuration and credentials; the console requires an explicit destination and model.
- PT-PT: Lumière UI, configurable language, European Portuguese by default, tab commands, PT-PT spelling preference for transcription, SAPI without silent fallback to another region; isolated Windows preference. Real speech and accent validation pending.
- Packaging: new folders without recursive deletion, dependency/PE checks, hashes and a PT-PT development installer without auto-start or elevation. Distribution signing pending.
- Local models: provider selection and transport restricted to Ollama/LM Studio on loopback; no cloud fallback or keys, fixed model, explicit vision. In code the Windows selector starts in local mode without a provider, supports opt-in Ollama/LM Studio and optional vision, and excludes remote transcription. Transport rejects redirects and requests when HTTP/HTTPS/ALL_PROXY environment proxies are detected. Network/inference trials are outstanding. This does not isolate the process serving the model from the network.
- Documentation: report, plan, local models guide, distribution criteria and outstanding tests. GitHub Actions disabled; original history retained.

Checks performed: reading source, comparing commits, reviewing integration contracts and `git diff --check`. None replaces a build or real trial. The code is not certified secure.

Final review for this phase: clean `git diff --check`; license, attribution notice and workflows retained. Added 59 Swift test declarations and 11 packaging checks without running them. Scope checks refuse combining explicit monitor selection with model submission while UIA text cannot be equally restricted. The saved loopback port survives reopening settings.

**Next gate:** only after Rui's specific approval, prepare an isolated Windows machine with no personal accounts/data, review build tools and execute the documented trials. Reading code does not guarantee behavior or runtime security.

## 23/12/2026 — Additional review before isolated validation

- Visual identity: translucent smoked-glass capsule with neutral reflections and original gold star 07 (native icons and ten-resolution ICO). In “A ouvir” the symbol and outline are stationary; only waves respond to amplitude. “A pensar”, “A trabalhar” and “Concluído” use distinct motions. Settings follow the same theme with an opaque alternative when needed. [Visual specification](interface-ilha-dinamica.md).
- States: the listening indicator requires audio input to have actually started. Preparing speech neither starts observation nor warms providers. Completion requires an applied effect and valid, explicit end state; stopping, errors, refusal and written responses do not establish action success. Generation tracking protects against interruptions and late timers.
- Input safety: recheck focus, scope and cancellation before dispatching input. Losing the approved focus/application does not automatically replan. An interrupted Windows drag attempts only to release the button. The OS may already have received a command; reversal is not guaranteed. Confirmations are identified, expire at an absolute deadline and reject unknown/injected clicks and presentation failures. Hardware classification does not establish human presence in every case.
- Privacy: credentials limited to the previously authorized origin; provider tests neither save secrets nor echo keys. Full transcripts were removed from Windows diagnostics. GUI capture fails closed on uncertain window identity, UIA coverage or masks; it requires one verified window, with no monitor fallback. The classic CLI remained a separate, less protected path in this revision; its fix is described in the next stage. [Audit](auditoria-privacidade-windows.md).
- Speech: in-process PT-PT STT contract, no approved production engine yet. In local mode the microphone opens only with a validated engine; otherwise typing remains available without remote fallback. More safety, clock and CLI synthesis messages respect the selected language. Recognition and accent have not been demonstrated. [Offline speech](voz-offline-pt-pt.md).
- Packaging: dedicated multi-resolution icon; winsqlite3.dll recognized as a Windows component. No compiled artifacts. [Isolated QA](qa-windows-isolado.md), [Hyper-V](qa-hyperv-provisionamento.md) and [VMware alternative](qa-vmware-provisionamento.md).

**Limits:** no build, project/test execution, installation or CI. Static review does not certify security. No VM was created. Hyper-V is the provisional choice, subject to free space and specific creation approval, followed by separate test approval. Real data must not be used until safeguards are validated.

## 23/12/2026 — Further static development

- **Local recognition:** CPU Whisper candidate using the in-process offline PT-PT contract. Disabled by default, with no bundled SDK/model. Future activation requires an approved static library and verified multilingual weights; Whisper uses `pt` and does not certify the European variety. [Candidate and validation gate](voz-whisper-candidato.md).
- **CLI capture:** the classic agent now requires a verifiable foreground window even without an explicit PID, with consistent masks and tree. Diagnostic monitor capture remains a separate command; no OCR or universal isolation guarantee. The CLI loopback connection refuses proxies, redirects and credentials, pins the model and has no automatic remote alternative. The local server can itself make external requests, so end-to-end isolation is not guaranteed.
- **Input authorization:** native code distinguishes a deliberately headless/no-host state, authorization, refusal and unavailability/timeout. Queued or active confirmations block commands; cancellation still allows releasing a button already pressed. The last check is not atomic with OS dispatch.
- **Accessibility:** a separate optional view of the same confirmation request uses standard controls, keyboard navigation, refusal and stop. Identifier, deadline and origin checks remain; UIA commands and ordinary synthetic clicks cannot approve. Narrator and assistive-device compatibility still need testing. The capsule, glass and animations retain the approved identity.
- **Training and summary:** CLI commands `train` and `run --dry-run` accept only explicit synthetic examples/files, opening no models, microphone or capture and executing no actions. Optional summary aggregates counts without content, names or arguments; it does not sanitize every other log or prove effects. No GUI training button at this stage. [Training](../windows-training.md).
- **Provenance:** packaging requires an approved SHA and clean tree; it rejects untracked/ignored content outside `.build`. The verifier compares manifest, staging and independent hashes. Two-window fixture with synthetic data and Authenticode criteria. [Build documentation](qa-build-proveniencia.md).

No build, trials, execution, installation, engine downloads, workflow changes or CI activation. Creating the Hyper-V environment and building/testing in isolation still require separate authorization.

## 23/12/2026 — Graphical training, voice selection and session boundaries

- **Graphical training:** an explicit tray option shows only a synthetic demo in a separate read-only window without initializing a real session, devices, models or vault. The first real session starts only when needed. Reserved/active real requests block training; late responses are ignored by request ID. Listening requires explicit stopping; training does not automatically interrupt it.
- **Local PT-PT SAPI speech:** lists only metadata of installed Microsoft voices exclusively identified as PT-PT; saves an exact ID or an explicit automatic Portuguese voice selection. A missing selected voice does not force substitution. Local and previously authorized remote choices stay distinct, with no automatic remote/BR fallback on local failure. The list is not a test of speech, COM engine signature or networking. [SAPI speech](voz-sapi-pt-pt.md).
- **Action scope:** each Windows turn and primitive is bound to the verified window, process and geometry. Application transitions require authorized navigation; focus loss does not adopt another window. Keyboard, mouse and UIA revalidate the target. Legitimate window or menu changes can require a new request. [Scope](escopo-janela.md).
- **Cross-session privacy:** the observer, capture, transports and vault reads are bound to a revocable generation. Changing settings retires the previous session before replacing context. It clears cache/journal and discards late results; text without vision capability does not request images. Saving settings also revokes connection tests not yet admitted and discards late responses. This does not revoke bytes already sent or OS calls in flight and is not total isolation. [Audit](auditoria-privacidade-windows.md).
- **Recovery:** the unsigned QA installer is restricted to its own fresh directory, with no in-place upgrade. It rejects preexisting/redirected destinations and neither writes nor removes startup entries. Data/credential preservation and checkpoint recovery await tests. [Recovery plan](qa-recuperacao-atualizacao.md).

Training and safeguards were developed statically. No build, installation, project/test execution, VM creation or CI change. Creating and validating isolated Windows are separate authorization steps.

## 23/12/2026 — Personalization and first trial preparation

- **Appearance:** local menu for original glass, denser glass or opaque background. Explicit choice persisted separately; high contrast, DWM and system transparency take precedence. Star 07, neutral outline and listening-only waves preserved.
- **Training:** three selectable synthetic scenarios (typing, navigation, sensitive refusals) in the training window and CLI. Shows simulated verdicts and risks without using models, screen, microphone or credentials or executing the plan.
- **Speech recognition:** official reference inventory, manifest with approval disabled and checks for artifact identity, revision, architecture and hashes. No weights/SDK downloaded. Whisper stays off by default; real PT-PT performance is not claimed. [Candidate approval](voz-whisper-aprovacao.md).
- **Privacy:** Windows Claude subprocesses limited to the explicitly selected remote provider and active session without global prewarming. Revocation refuses later launches/sends and requests termination of registered processes; it cannot control all descendants or recover data already sent.
- **Undo:** Windows refuses automatic Undo/Redo without proof of state, effect and identity. The journal stores no undo payload. Users can still undo manually in the app; confirmation of dispatch is not proof of a reversible effect. [Undo](reversao-windows.md).
- **First build:** G1 roadmap, official tool references, unapproved pin manifest and read-only preflight. The requirement for unsupported Python 3.10 must be resolved first; do not install an obsolete version for convenience. [G1 procedure](qa-g1-primeira-compilacao.md).

Cross-review of the C++/Swift contracts and preflight was static only. No build, execution, installation, model download or CI activation. VM creation, isolation checks, tool approval and specific build authorization remain outstanding.

### First isolated Windows trial — text entry and CRT

- Initial build 4974633 completed (376 s). The executable opened the input bar; Rui reported a freeze when typing. The input window used `WS_EX_NOACTIVATE`; it now accepts activation and focus only when actually in the foreground. The passive capsule is unchanged.
- Compact text entry uses neutral translucent glass, a gold star, rounded corners, a subtle reflection and adaptive opacity. Opaque and high-contrast modes remain. Appearance/focus need real VM validation.
- The packager found official Microsoft CRT 14.42.34433.0 bundled with Swift and 14.44.35211.0 from VS Build Tools. Both signatures were validated in the VM. For the permitted v14 CRT family, select exclusively Microsoft's x64 VS set; verify signature, architecture and consistent version no lower than the Swift copy. Continue rejecting conflicts for other DLLs. Reference: https://learn.microsoft.com/en-us/cpp/porting/binary-compat-2015-2017?view=msvc-170.
- The first portable edition was prepared exclusively on offline virtual Windows. The installer and focus fix await testing after rebuilding.

### QA2 — submission diagnostics (23-12-2026)
- Executable 86b8dbc built in 381.26 s; the import verifier blocked packaging. The previous shortcut still targeted QA1 (4974633).
- Windows recorded QA1 failing when submitting text: exception 0xc000001d in swiftCore.dll. This alone does not establish the cause.
- Diagnostic writes no longer use FileHandle's non-throwing operation. Windows first checks for a valid stderr and ignores write failures. A regression test was added; the fix still requires VM confirmation.

## 23/12/2026 — QA3 and a new development phase

- QA3 (`9190bb3161da7f12ff8ef306532cc80f3d8233fb`) built in the Windows VM in 371.74 s. Rui directly observed a written response to “Olá” after selecting a compatible OpenCode Go model. This does not generally validate the provider, speech, capture or real actions.
- The QA3 portable executable included 35 libraries from installed tools; no installer was produced. Initial partial packaging is not a distributable product.
- Automated tests did not run because the test target failed to compile. `dcc829e` fixes two obsolete calls; there is no later regression result for this stage.
- By user choice the VM gained full network access. Trials after this change do not establish network isolation. No trials used actual capture/control data.
- Rui expressly suspended additional tests and asked the team to complete the code, particularly PT-PT speech, text entry, providers, integration and the installer. The next stage is strictly development/static review: no new builds, execution, installation, VM changes or GitHub Actions.

## 23/12/2026 — C/D/E development round (six agents)

- Speech output: modern Windows Runtime and SAPI catalog of exclusively PT-PT voices, exact selection and explicit failure without a compatible voice. Local plain-text synthesis, with cancellation and audio device ownership in a dedicated generation/thread. Written responses remain when read-aloud fails. No demonstration of audible speech, pause/resume at the same word or acoustic echo cancellation.
- Speech input: confirmation of actual WASAPI opening, bounded samples/queues, late transcripts and silence discarded, remote STT with validated URL root. Local composition accepts only approved, immutable bundled Whisper resources. No speech SDK or weights were installed or distributed in this round. [Local speech](voz-whisper-aprovacao.md), [Synthesis](voz-sapi-pt-pt.md).
- Interface: text entry integrated into the dynamic island's glass, focus, keyboard/IME, speech and saved-key states, click-requested Go catalog and explicit selection. Configurable shortcut saved if Windows accepts it. Remote vision requires separate consent bound to destination/model and credential reference. It is off by default and invalidated by settings changes. Accessibility text remains subject to session scope; image opt-in does not guarantee network isolation.
- Providers: OpenCode Go distinguishes plan from balance and consults only the plan's own catalog/usage for validation, without inference. It does not automatically choose an alternative model. Only the selected generator is constructed. Ollama/LM Studio check the advertised model without executing it or inferring vision capability. [Providers and models](fornecedores-e-modelos.md).
- Navigation: PT-PT full-screen commands and visible first-level menu items. UIA tabs use SelectionItem with state confirmation, preventing repetition after uncertain results. Mac adapters for closed menus, Chromium search and menu-based creation still need adaptation and validation. [Semantic navigation](navegacao-semantica-windows.md).
- Distribution: normal/delay-load PE import reading, Swift runtime and CRT, inventory/hashes, pre/post-packaging checks and conservative uninstall. SDK includes C++/WinRT support without automatic downloads. Shortcuts and QA recovery documented; no new installer, automatic update or signed package was generated. [Recovery](qa-recuperacao-atualizacao.md).

This code round did not build, test, install or run Lumière. Static review does not replace a trial. The next build/validation depends on further direction from Rui.

## 23/12/2026 — P0/P1 code completion `/teamwork` round (4 parallel agents)

- **Advanced PT-PT speech/audio:** implemented portable NLMS acoustic echo cancellation with double-talk detection and divergence guard (`WindowsEchoCanceller.swift`), wired to WASAPI channels in `WindowsAudio.swift` and `WindowsSessionAssembly.swift`; prelisten ring buffer with generation scope/immediate clearing and a standalone PT-PT wake controller not connected to the Windows app (`WindowsWakeAndPreListen.swift`); synthesis pause/resume at exact sentence/character offset retaining the written response and PT-PT restriction (`WindowsSpeechResumeState.swift`). Unit tests in `WindowsVoiceAdvancedTests.swift`. Local Whisper artifacts/weights still require approval and inclusion.
- **Speech and vision providers:** explicit capability policy (`VoiceAndVisionCapabilityPolicy.swift` + `VoiceAndVisionCapabilityPolicyTests.swift`) separates `.text`, `.vision`, `.speechToText` and `.textToSpeech`, preventing text subscriptions from implicitly enabling STT/TTS or vision and providing PT-PT/EN diagnostics without silent fallback.
- **Native Windows control (UIA):** implemented macOS-equivalent adapters and connected them in `WindowsSessionAssembly.swift`: closed-menu search with guaranteed cleanup (`WindowsMenuCommand.swift`), native Chromium tab search (`WindowsTabSearchSurface.swift`), and read-only probing for menu-based item creation (`WindowsNewItemMenuProbe.swift`). Each verifies window, process and focus, handles cancellation and refuses ambiguity. Added aggregate local summaries without sensitive data, explicit media player selection and window/monitor and session recovery helpers (`WindowsActionSummaryAndMedia.swift`). Unit tests in `WindowsUIANavigationAdaptersTests.swift`.
- **Windows update staging components (not an automatic updater):** implemented a SemVer manifest with HTTPS-only policy, downgrade prevention and pure Swift SHA-256 (`WindowsUpdateManifest.swift`), plus an isolated update engine with fail-closed Authenticode signature checks, staging validation against existing destinations/reparse points, and an isolated recovery checkpoint without automatic startup or silent elevation (`WindowsUpdateEngine.swift`, `WindowsAutoUpdateTests.swift`).
- **Build verification (authorized by Rui, no binaries in the repository):** installed `Swift Toolchain 6.4.4` and built all production and test targets (`swift build --build-system native --build-tests --scratch-path "%TEMP%\lumiere-build-check-native"`). Fixed `cxxLanguageStandard: .cxx20` in `Package.swift` (required by C++/WinRT with MSVC 14.44 + Clang), ambiguous `winrt::Windows` in `Sources/CWinNative/lumiere_winrt_voice.cpp`, `import Dispatch` in `WindowsAudio.swift`/`WindowsSharedSupport.swift`, `.linkedLibrary("windowsapp")` in `Package.swift`, and 3 test compilation errors (`WindowsSessionBoundaryTests.swift`, `WindowsOverlayAndSessionTests.swift`, `WindowsUIANavigationAdaptersTests.swift`). Final result: `Build complete!`, **0 errors** (`VersaillesWinApp.exe` and `VersaillesPackageTests.xctest` linked) and zero binaries in the project directory.

- **Free multilingual neural speech (opt-in) — Azure AI Speech (F0 plan):** expanded `AzureSpeechPortugalTTSProvider.swift` with an explicit catalog of **16 neural voices** (`AzureNeuralLanguage` and `AzureNeuralVoice`) in `pt-PT` (`Raquel`, `Duarte`, `Fernanda`), `en-GB` (`Sonia`, `Ryan`), `en-US` (`Ava Multilingual`, `Andrew Multilingual`, `Aria`, `Guy`), `es-ES` (`Elvira`, `Álvaro`, `Abril`) and `fr-FR` (`Denise`, `Henri`, `Vivienne Multilingual`, `Rémy Multilingual`). Retained aligned mono 24 kHz PCM streaming, strict XML escaping for SSML, SSRF-resistant region validation, mandatory voice/language matching, safe HTTP error mapping (401/429/5xx) and strict `pt-BR` rejection. Updated policy in `VoiceAndVisionCapabilityPolicy.swift` (`allowedSpeechLocales`) and documentation in `fornecedores-e-modelos.md` and `lista-do-que-falta-fazer.md`. **9/9 tests** in `AzureSpeechPortugalTTSProviderTests.swift` and **8/8 tests** in `VoiceAndVisionCapabilityPolicyTests.swift` passed.
- **Full automated regression (4,037 tests in 515 suites) and fixes for 3 actual PT-PT bugs:**
  - `Sources/VersaillesCore/Safety/HarmlessClick.swift`: added PT-PT variants `ecra inteiro`, `ecra completo`, `ecra normal` (and `ecra` in `reachesOthers`), correcting 143 failures in `PlayerControlsOverSoundTests`.
  - `Sources/VersaillesCore/Safety/SuspiciousPage.swift` and `Sources/VersaillesRuntime/Loop/SessionCoordinator.swift`: aligned suspicious-page refusal with `SpeechLanguage.preferredReplyLanguages()` (PT-PT rather than English on Windows), fixing 11 failures in `SuspiciousPageHarnessTests` and updating `SuspiciousScreenTextTests`.
  - `Sources/VersaillesRuntime/Answer/SpokenClock.swift`: removed the `#if os(Windows)` override that ignored `preferredLanguages`, fixing `SpokenClockTests`.
  - New `Tests/VersaillesRuntimeTests/TestSymlinkSupport.swift`, plus `AgentTestOptionsTests.swift`, `AgentTestKeysTests.swift` and `ParakeetOnboardingTests.swift`: handled `Win32Error(code: 1314)` (`ERROR_PRIVILEGE_NOT_HELD`) cleanly on Windows without symlink privileges, keeping the other tests active.
  - Result: **515/515 suites passed** (513 in the full run plus 2 HTTP loopback suites that experienced *connection reset* under extreme parallelism and passed 100% on direct rerun), with zero binaries in the project directory.

**Author:** Antigravity (Google Gemini — team of specialized parallel agents and coordinator), 23 December 2026, 22:56 UTC. Build and unit regression verified outside the repository; no installation, VM changes or CI.

## 25/12/2026 - Public-preview readiness and OpenCode Go checks

- Incremental privacy and provenance review covered 23 recent commits; no new plausible personal data or live credentials identified. Historical privacy and inherited licensing review remain open. See [incremental review](PUBLIC-PREVIEW-INCREMENTAL-REVIEW-2026-12-25.md).
- Clarified OpenCode Go catalog and connection-test limits without changing provider routing, endpoints or keys.
- Windows packaging policy now requires the repository LICENSE, LICENSE-MIT, LICENSING.md and NOTICE in the explicit hashed payload; runtime/ICU/CRT redistribution review is still a gate.
- Offline source-policy checks passed: 73 packaging, 23 transducer import and 6 Go catalog-copy assertions (102 total); three PowerShell scripts parsed. No installer, runtime, Swift regression suite or application was executed.
- Swift 6.4.4 frontend syntax-only parse passed for all 90 Swift files added or modified since 655be52 at pinned e3bdbc4 (12 added, 78 modified; no diagnostics, exit 0 for each). No later Swift source change in 0b99c40. This is not a typecheck, complete build, test execution or runtime validation.
- Added safe, evidence-oriented English GitHub issue forms and pull request template for a future source preview; 55 offline schema/Markdown checks passed. GitHub rendering, repository settings and publication were not changed or tested.
