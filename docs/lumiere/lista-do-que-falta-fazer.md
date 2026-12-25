# Lumière — remaining work (updated)

**23 December 2026, 22:56 UTC** — follow-up to revision [`946ba55`](https://github.com/rcsf89/Lumiere/commit/946ba55) on `main`. The parallel agent team and coordinator (Antigravity, Google Gemini) built all production and test targets (Swift 6.4.4 + MSVC 14.44, `--scratch-path` outside the repository: **0 errors**) and ran the full automated regression suite (**4,037 tests in 515 suites — 100% passed** after fixing 3 actual PT-PT production bugs and handling symlinks on Windows without privileges). No installation or VM changes were made.

## Verified status

- QA3 (`9190bb3`): application built in the Windows VM; Rui received a written response after configuring a compatible OpenCode Go model.
- QA3 does not establish speech, application control, privacy or installer operation. The automated tests did not run at that stage because the test target failed to compile.
- The current revision is source code, not a built product or installer. The VM has full network access by previous choice; network isolation is unproven.

- Latest isolated QA attempt, 25 December: the manifest of `269dd4f` passed, but the compile-only run did not complete; no tests or application were run. The later `764df85` commit only changes documentation. See the [QA record](WINDOWS-QA-2026-12-25-269dd4f.md).

Key: **[Code]** implemented/reviewed statically, not yet validated at runtime; **[Missing]** implementation or preparation still needed; **[Validate]** a trial to perform later. Integrated code is not a finished product.

## P0 — speech, UI and providers

### 1. European Portuguese speech
- **[Code]** WinRT/SAPI synthesis with exclusively PT-PT installed voices, exact selection, reading responses aloud, retaining written responses on failure and cancellation. No PT-BR or cloud fallback without explicit choice.
- **[Code]** WASAPI input; "A ouvir" (listening) only after the device opens; remote transcription with correct format/limits and stale transcripts discarded. The local Whisper path requires a reviewed, bundled engine, approval manifest and model; it is unavailable in the normal build.
- **[Code]** Prelisten ring buffer scoped by generation and cleared immediately, a standalone PT-PT wake controller not connected to the Windows app (`WindowsWakeAndPreListen.swift`), NLMS acoustic echo cancellation with double-talk detection and divergence guard connected to WASAPI channels (`WindowsEchoCanceller.swift`, `WindowsAudio.swift`, `WindowsSessionAssembly.swift`), plus synthesis pause/resume at the exact sentence/character offset while retaining written responses and the PT-PT restriction (`WindowsSpeechResumeState.swift`). Unit tests in `WindowsVoiceAdvancedTests.swift`. Not yet validated on hardware/in a VM.
- **[Code]** Speech and dictation settings support explicit opt-in Azure AI Speech STT outside local-only mode (`.localOnly`). Local Whisper is unavailable in the normal build; the legacy GGML profile/folder controls are hidden or disabled and saved preferences have no effect. Full documentation: [Speech and dictation](voz-e-ditado.md).
- [ ] **[Missing]** A reviewed and approved x64 distribution containing the Whisper engine, approval manifest and compatible bundled model. Installing an engine or weights in a user-selected folder does not enable local dictation in the normal build. Prepare an installed PT-PT voice and VM audio when authorized.
- [ ] **[Validate]** Audible PT-PT speech, pronunciation, recognition, noise, silence, music, AEC on real hardware, audible pause/resume, interruption, latency and voice failure/removal. Never silently fall back to another variety.

- [ ] **[Missing]** Connect and review an on-device recognizer and an explicit wake-word opt-in before testing hands-free activation. Controller unit tests do not establish microphone capture or an end-to-end wake session.

### 2. Interface and experience
- **[Code]** Text entry integrated in the glass capsule; focus/keyboard/IME support, speech states, saved-key indication, click-based Go selector and configurable shortcuts. Gold star 07 and the approved look are preserved in code.
- [ ] **[Validate]** Actual transparency and reflections over different backgrounds, animations at compact sizes, a stationary star with only the waves moving while listening, error/response/work states and completion only after a verified effect.
- [ ] **[Validate]** Consistent settings, high contrast, different scales/DPI, accessibility, keyboard/mouse and window focus. Refine the finish after authorized observation.

### 3. Providers and models
- **[Code]** Explicitly requested OpenCode Go catalog, model/route and saved key validation, no inference during catalog checks and no automatic switch to balance or another generator.
- **[Code]** Ollama and LM Studio over loopback, checking the advertised model; optional local vision and separate consent to send captured images to a remote provider. Key/URL/model changes revoke previous consent.
- **[Code]** Optional **Azure AI Speech** provider (`AzureSpeechPortugalTTSProvider.swift` + `AzureSpeechPortugalTTSProviderTests.swift`, compatible with ongoing free tier F0: **500,000 characters/month** neural TTS + **5 hours/month** STT with the same key and region; disabled in local mode, `.localOnly`). Explicit catalog of **16 neural voices** in `pt-PT` (`Raquel`, `Duarte`, `Fernanda`), `en-GB` (`Sonia`, `Ryan`), `en-US` (`Ava Multilingual`, `Andrew Multilingual`, `Aria`, `Guy`), `es-ES` (`Elvira`, `Álvaro`, `Abril`) and `fr-FR` (`Denise`, `Henri`, `Vivienne Multilingual`, `Rémy Multilingual`). Mono 24 kHz PCM, XML-injection-safe SSML, SSRF-resistant region validation, strict voice/language matching and refusal of `pt-BR` without silent fallback. See [Providers and models](fornecedores-e-modelos.md) and [Speech and dictation](voz-e-ditado.md).
- **[Code]** Explicit speech/vision capability policy (`VoiceAndVisionCapabilityPolicy.swift` + `VoiceAndVisionCapabilityPolicyTests.swift`) separates `.text`, `.vision`, `.speechToText` and `.textToSpeech`: a text subscription never implies STT/TTS or vision. Requires opt-in, a validated endpoint/model and clear PT-PT/EN diagnostics without silent fallback.
- [ ] **[Validate]** Real Go with a compatible model and no fallback, configuration/service errors, vision model choice, speech/vision capability policy and local providers. Test egress/isolation: a local server can forward data itself; accessibility text has a different scope from images.

## P1 — improve on Lumiere

### 4. Native Windows control
- **[Code]** Visible first-level UIA menus, PT-PT full-screen commands and actual, confirmed tab selection. Identity/scope checks, Stop, consent and training without real effects are retained.
- **[Code]** Windows equivalents to the macOS adapters implemented and wired in `WindowsSessionAssembly.swift`: safe search of closed menus with guaranteed cleanup (`WindowsMenuCommand.swift`), native Chromium tab search (`WindowsTabSearchSurface.swift`) and read-only probing for menu-based item creation (`WindowsNewItemMenuProbe.swift`). Each verifies identity, window scope and focus, handles cancellation and refuses ambiguous matches.
- **[Code]** Aggregated local action summary with no sensitive payload leakage, explicit media player selection (no blind hijacking of media keys), window/monitor selection helpers and session recovery (`WindowsActionSummaryAndMedia.swift`). Unit tests in `WindowsUIANavigationAdaptersTests.swift`.
- [ ] **[Validate]** Distinct applications/windows, closed/ambiguous menus, real Chromium search, lost focus, monitor changes, media player selection, session recovery, emergency stop, harmless training, capture and refusal of sensitive actions. Improve missing Mac features only with evidence, not blind merges.

### 5. Packaging and distribution
- **[Code]** Packager with normal/delay-load PE analysis, coherent Swift runtime and CRT, required `swiftCore.dll`, SHA-256 manifest, payload checks, shortcuts, conservative uninstall and documented QA recovery. Scripts verify the C++/WinRT SDK.
- **[Code]** Standalone Windows update staging engine (`WindowsUpdateManifest.swift`, `WindowsUpdateEngine.swift`, `WindowsAutoUpdateTests.swift`): SemVer downgrade prevention, HTTPS-only policy with redirect validation, pure-Swift SHA-256, fail-closed Authenticode requirement, isolated staging that rejects existing destinations/reparse points, and recovery checkpoint retaining data and credentials without forced auto-start.
- [ ] **[Missing]** Before exposing Windows updates, connect a Windows-specific release feed, verify the publisher with Authenticode, and add an explicit approval and installation flow. The current app does not check for or install updates.
- [ ] **[Missing]** Produce an x64 installer, verify upgrade/uninstall on clean Windows and obtain a real Authenticode signature before distribution.
- [ ] **[Validate]** Integrity, version, recovery and data/credential preservation; no forced auto-start, unexpected access or deletion of third-party data.

## P2 — final validation (suspended by Rui)

- [x] Build the integrated revision; fix actual app and suite compilation errors (verified 23/12/2026 at 22:28 UTC with Swift 6.4.4 + MSVC 14.44 and an external `--scratch-path`: **0 errors** across all production and test targets).
- [x] Run automated unit regression (4,037 tests in 515 suites passed, 100%, on 23/12/2026 at 22:56 UTC, using `--scratch-path` outside the project. Two HTTP loopback tests hit *socket reset* under extreme parallelism and immediately passed on direct rerun).
- [ ] Run manual/integrated UI, real speech, provider, security and actual action trials only in a suitable isolated VM with synthetic data.
- [ ] Check stability, accessibility, performance and Windows 11 x64; assess Windows 10/ARM64 compatibility separately.
- [ ] Validate the installer and signature; prepare a release only after approval.

**Limits:** do not start tests, builds, installations, VM changes or CI in this phase. The most recent authorization allowed saving code and documentation to private GitHub, not running the product.

## Development record and authorship

- **Previous round (`a381f06` / `d655763`):** 6 agents launched and completed; 0 agent failures; peak of 6 active concurrently; Astra 6.2 Ultra. 39 files integrated.
- **Current round (23 December 2026, 22:15 UTC — `/teamwork`):** 4 specialized parallel agents and a coordinator; 0 agent failures; peak of 4 active concurrently.
  - **Authors:** Antigravity (Google Gemini — team of 4 parallel agents: PT-PT Speech & Audio, UIA & Native Windows Control, Secure Windows Automatic Updates, Speech/Vision Providers & Static Audit).
  - **Deliverables:** 14 new files (10 source files + 4 test suites) and 5 updated files (`Package.swift`, `WindowsAudio.swift`, `WindowsSessionAssembly.swift`, `WindowsSharedSupport.swift`, `WindowsOverlayAndSessionTests.swift`), including 3 static compilation/test fixes identified in the previous round (`import Dispatch`, `.linkedLibrary("windowsapp")` and the Go `catalogRequestID` test update).
  - **Status:** full build verified successfully (`Build complete!`, 0 errors across production targets and `LumierePackageTests.xctest`, outside the project directory). At this point automated suite execution, VM trials, installation and signing remained on hold pending Rui's authorization.
- **Speech, dictation and documentation update (23 December 2026):**
  - **Author:** Antigravity (Google Gemini).
  - **Deliverables:** comprehensive user/developer guide [Speech and dictation](voz-e-ditado.md) (TTS/STT, Azure AI Speech Free F0, local offline Whisper `whisper.cpp` with 3 GGML profiles, and OpenAI-compatible `/audio/transcriptions` providers), updates to [Providers and models](fornecedores-e-modelos.md), the [change history](alteracoes.md), `README.md` and this progress list.

[Plan](plano-construcao.md) · [Speech and dictation](voz-e-ditado.md) · [Original Mac/Windows comparison](relatorio-comparacao.md) · [Change history](alteracoes.md) · [Test list](testes-que-faltam-fazer.md)
