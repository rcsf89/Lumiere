# Development plan — Lumière

**Goal:** build a native Windows personal assistant that improves on the original baseline, with first-class European Portuguese, local support and explicit control over screen access, microphone access and actions.

## Origin and scope

- Private repository: https://github.com/rcsf89/Lumiere.
- Windows baseline: `8bd9566f19f9fcd37a89172a530d1c38cf81b608`, from `danjour/Versailles:feat/windows-port` (PR #406).
- Mac reference: `b5c519000b333ba0259d691f64eaaf6d7ba2d00f`, from `graseeel/Versailles:main`, on `upstream-mac`.
- Preserve history, LICENSE and NOTICE (Apache-2.0). The application is named Lumière; inherited technical names may remain while necessary for compatibility.
- **Prohibited in this phase:** do not build, run tests that execute application code, install, create installers, run project scripts or enable GitHub Actions until a security review and specific authorization from Rui. Nothing is to be published as a finished application.

## Phase A — security and static baseline (changes integrated; no execution)

1. Disable history by default, allow explicit opt-in, clear the index on revocation and separate credentials and configuration from the original project.
2. Strengthen confirmation of installations/file deletion and safeguards against instructions embedded in pages or notes; incorporate selected Mac fixes.
3. Reject an invalid or ambiguous capture scope rather than switching monitors/windows; protect credentials and metadata; clearly identify what is not yet an action sandbox.
4. Package without recursively deleting a specified folder or downloading files automatically; record an artifact inventory and hashes. Do not run the installer in this phase.
5. PT-PT: interface, selectable language, written requests, voice commands and local voice selection without a Brazilian fallback; write tests without running them.
6. Local models: assess Ollama and LM Studio over loopback for text/vision, without cloud keys or remote fallback in this mode. Do not promise offline speech before implementing and validating local STT. Remote provider selection must be explicit.
7. Integrate and statically review the commits. Save the changes and list outstanding tests; code inspection alone does not certify security.

## Phase B — controlled validation of the baseline (awaiting approval)

Use isolated Windows 11 x64, a standard user, synthetic data and no personal accounts. Validate reproducible builds, local commands, the window boundary, refusal of dangerous actions, stopping and the absence of unexpected traffic. Use only a local/test network, mock provider and fictitious credentials; any real access requires authorization. Test two monitors, different scales, windows in the same browser, focus changes and monitor loss. Do not test on the personal PC before the isolated trial is approved.

## Phase C — European Portuguese and local mode

Complete the PT-PT vocabulary and interface, optional offline STT and PT-PT TTS with voice selection by name/preview. Validate speech recognition, replies, interruption, latency and use in noise. Test Ollama/LM Studio with a vision model and local or mock providers. In local mode, do not move data to the cloud or fall back to another provider; indicate clearly when only text is available. Local model support does not guarantee offline operation of external model software: test its network behavior.

## Phase D — go beyond the Mac version

Add menus/tabs through UI Automation and semantic alternatives, better session recovery, native window and monitor selection, customizable shortcuts, pause/emergency stop, accessible confirmation (Narrator and keyboard), harmless training mode, explicit media player choice, latency metrics and a local action summary free of secrets. Add speech with an optional wake word, echo and music filtering, and interruption during playback. Update the shared engine with tests for every change rather than merging upstream blindly.

## Phase E — distribution and QA

After approval and testing, inventory dependencies and hashes, verify provenance and Authenticode signing before distribution, and validate installation/upgrade/uninstallation on clean Windows without the toolchain. Check stability, privacy and PT-PT. Do not force automatic startup, elevated privileges or external networking. ARM64, earlier Windows versions and accessibility have their own matrix.

## Completion criteria

- Phase A: integrated static review, differences identified, no build or execution.
- Phase B: isolated build and QA tests demonstrated with retained results; absence of evidence must never be reported as success.
- Phases C/D: language/provider choices preserved, confidentiality verified and controlled real tasks with reliable cancellation.
- Phase E: validated, signed package with no unexpected permissions or secrets in the repository; Rui's approval before installing/distributing.

See also the [initial report](relatorio-comparacao.md) and [distribution document](../lumiere-distribuicao-windows.md).

## Execution status — 23/12/2026, 21:45 UTC

The initial authorization allowed building and testing in the dedicated VM. QA3 built successfully and Rui confirmed a written response from OpenCode Go. The automated tests did not run; audible speech, real native control, local-mode privacy and the installer remain unvalidated. The latest authorization suspends trials: complete the code in phases C, D and E first, without building, testing, installing or enabling CI. The VM's full network access is not proof of isolation. Apply this latest instruction when reading the historical authorization steps above.
