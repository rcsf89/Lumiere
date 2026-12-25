# Selective Versailles Windows integration — 24/12/2026

Private baseline 270cce3ca69016631f4a1c271176bb0248a8f907; intermediate revision 0927871f97cf3f548d7b6a5cb479014d14315c45 preserves the seven earlier patches. Public source 64dc63b5eef184e50a65d16b1de0d8952bc06d5c, PR #406. Four Astra 6.2 Ultra agents; there was no build, execution, testing, model download or publication.

## Integrated in code
- WASAPI: continuous PCM conversion, cancellable draining, microphone queries in STA/MTA and callback protection when disconnecting a device. Echo cancellation, SAPI and PT-PT were preserved.
- UIA: serialized traversals/lists, guarded initialization and safe failure; Office names and PT-PT aliases distinguish opening an application from opening a document. Window capture safeguards were not relaxed.
- Local recognition: Parakeet/Fluid Speech Pro catalog, sizes and SHA hashes for graphs/tokens/sidecars, fixed local paths, explicit selection and an adapter for an approved static Sherpa-ONNX build. No engine or models are included; it does not load a dynamic DLL or fall back to the cloud. Recognition remains unavailable without an approved static build, complete SHA metadata, verified models and a PT-PT test.
- Interface: full multiline paste, a capsule expandable to three lines that hides before submission, reopening minimized/hidden Settings, an explicit dictation-engine selector, preference persistence only after configuration is accepted and immediate revocations. The gold star, glass style and existing animations are retained.
- Bar theme: dark glass by default, light glass or an option to follow the Windows theme. Independent glass density; Windows contrast preferences take precedence. Confirmations and privacy are unchanged.

## Outstanding validation
The fixes passed Git applicability and formatting checks. Regression tests were written but not run. The following still require a Windows build and validation: audio/hardware and microphone loss, UIA concurrency, application vs. document aliases, accessibility and DPI, paste and focus, transparency/contrast across themes, preference storage, static dependencies/models and PT-PT dictation. This is not a distributable release. The original checkout and remote repository remain intact.

## Final review and build handoff — 25/12/2026

- Four final fixes were added: continuous 24 to 16 kHz conversion of the echo reference and invalidation on interruption; exact Windows aliases and ambiguity rejection; full paste and per-engine resource control; optional x64 CPU static Sherpa build profile with a closed dependency inventory.
- Handoff to the other model: build the ordinary Windows configuration first and run the suites and new regressions, including `WindowsEchoReferenceRateTests`, `WindowsApplicationControllerTests`, `WindowsLocalSpeechEngineTests` and `WindowsSessionAssemblySettingsTests`. Test the UI and PT-PT speech on the real configuration; do not run on the personal computer without authorization. Then follow [the static engine guide](../windows/local-transducer-build-pt-PT.md) if dependencies and weights have been properly approved.
- Validation was exclusively static (`git apply --check`, `git diff --check` and syntax analysis of the new script). No build, execution or testing in this round. Always-on wake word and installation of signed updates remain disabled until the required dependencies, consent and identity/signature checks exist; do not enable them by default. Models were not downloaded.
- Rui authorized delivery to the private repository's main branch. The personal checkout, VM and GitHub Actions status are unchanged. This is neither a release nor proof of operation.

## Build, fixes and automated validation — 25/12/2026

Verified baseline: `6b3908acd849de89d8d76c7bb7062a66dfa6c119` (including `0927871` and `9dc4d10`), built on Windows using **Swift 6.4.4** (`x86_64-unknown-windows-msvc`) via `scripts\build-windows.cmd` with `--build-system native`.

> Toolchain note: the default `swiftbuild` engine in Swift 6.4.4 fails in `CWinNative` (`'winsqlite/winsqlite3.h' file not found`) because it does not propagate MSVC/WinSDK's `%INCLUDE%` to `clang.exe`. Use `--build-system native` as specified in `.github/workflows/ci.yml` and `scripts/package-windows.ps1`.

### Bugs and warnings found and fixed
- `Sources/VersaillesWindows/WindowsUpdateEngine.swift`: qualified all 5 instances of `UUID` as `Foundation.UUID` (lines 393, 414, 478, 486 and 638), resolving ambiguity with `WinSDK.UUID` (`rpcdce.h`) and the cascading error at `if case .remote(let id) = payloadSource` (line 516).
- `Sources/VersaillesWindows/WindowsAudio.swift`: added explicit `[self] in` capture to `lifecycle.async` (line 107) to eliminate the Swift 6.4 `#ImplicitStrongCapture` warning.
- `Sources/VersaillesWindows/WindowsSessionAssembly.swift`:
  - `localSpeechEngine` now explicitly rejects non-string or invalid values when the key is present, requiring `policy == .localOnly` and `WindowsLocalSpeechEngine.canSelect(raw)`.
  - Saving `whisperModelProfile` and `whisperModelDirectory` to `UserDefaults` was deferred to `acknowledgeSaved(_:)` after a successful commit to avoid premature preference mutation on rejected forms. Both the `none`/local and `configured` paths still save the values.
- `Tests/VersaillesWindowsTests/WindowsSessionAssemblySettingsTests.swift`: added regression test `rejectedFormDoesNotMutateWhisperPreferencesOrAcceptInvalidLocalSpeechEngine()` for an invalid form containing Whisper changes, a non-string `localSpeechEngine` (`123`), an unavailable engine (`parakeet-v3` without the static runtime) and `localSpeechEngine` under `sessionProviderPolicy: "configured"`.

### Build and test results
- **Debug + tests** (`swift build --build-system native --build-tests`): `Build complete! (81.13s)` — **0 errors** and **0 warnings** from project code (warnings only from SDK `WinSDK.swiftmodule`, the `.build\debug` symlink and deprecation of `--build-system native`).
- **Release GUI** (`VersaillesWinApp` with `-Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup`): `Build of product 'VersaillesWinApp' complete! (427.41s)` — `VersaillesWinApp.exe` (`55,1 MB`). It was not run interactively on the host.
- **Total executed:** **4,081 tests across 522 suites**, **0 failures**:
  - `VersaillesCoreTests`: **776 tests / 97 suites** (34.409 s)
  - `VersaillesPlatformTests`: **48 tests / 4 suites** (0.046 s)
  - `VersaillesProvidersTests`: **290 tests / 34 suites** (1.034 s)
  - `VersaillesRuntimeTests` (`--skip wordsThatKeepChangingNeverPayForADraft`): **2,777 tests / 344 suites** (37.936 s)
  - `VersaillesWindowsTests`: **190 tests / 43 suites** (7.328 s), including `WindowsEchoReferenceRateTests`, `WindowsOfficeAliasTests`, `WindowsApplicationController installed applications`, `WindowsLocalSpeechEngineTests`, `WindowsMicrophoneApartmentTests`, `WindowsSessionAssemblySettingsTests`, `WindowsSpeechAndWhisperSettingsTests`, `WindowsAutoUpdateTests`, `WindowsPreListenRingBuffer`/wake and `WindowsSpeechPause/Resume`.

### Cleanup
All build artifacts (`.build/`, including `VersaillesWinApp.exe`, intermediate binaries and test binaries) were deleted from the PC after tests were completed and verified.

### Manual QA still pending
The following remain unvalidated in a real environment/VM: audio hardware and microphone loss, UIA concurrency, application vs. document aliases on the actual system, DPI/accessibility, multiline paste and focus, transparency/contrast in all 3 bar themes (`dark`/`system`/`light`), actual day-to-day preference persistence, and building/testing the static Sherpa-ONNX backend with approved models and PT-PT dictation.
