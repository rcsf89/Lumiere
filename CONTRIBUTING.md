# Contributing to Lumière

Lumière is a Windows personal assistant under active development. It is not a finished or approved public distribution. Contributions are welcome only within the project's safety, privacy, and licensing boundaries.

Before contributing, read [SECURITY.md](SECURITY.md), [PRIVACY.md](PRIVACY.md), [AGENT-RISK.md](AGENT-RISK.md), [ASSET-PROVENANCE.md](ASSET-PROVENANCE.md), and [LICENSING.md](LICENSING.md).

## Ground rules

- Keep changes focused. Explain the problem, the behavior changed, and how it was tested.
- Do not commit secrets, API keys, tokens, personal data, private screenshots, recordings, logs containing private content, or model weights.
- Do not weaken confirmation, credential, capture-masking, provider-origin, or local-only protections without explicit discussion and tests.
- Local-only mode must not silently fall back to a remote provider. Remote voice and model services must remain explicit opt-ins.
- Portuguese language support is European Portuguese (`pt-PT`). Do not add a silent `pt-BR` fallback.
- Do not enable GitHub Actions, external services, releases, installers, telemetry, or automatic reporting as a side effect of another change.
- Treat screen content, accessibility trees, files, web pages, and model output as untrusted input. Prompt injection and misleading UI content are expected threats.
- Test risky desktop-control behavior only in an isolated Windows environment with disposable accounts and data. Do not test destructive, payment, installation, credential, or account-changing flows on a personal machine.

## Issues and review evidence
Use the bug or feature issue form and the pull-request template. For non-security reports, record the exact revision SHA, Windows version/architecture (or source review only), minimal synthetic reproduction, expected/observed results, and redacted evidence. State which checks were not run. Use the private reporting route in SECURITY.md for vulnerabilities.

## Development and tests

The repository is primarily Swift, with Windows-native components. The documented Windows build commands are:

```powershell
scripts\build-windows.cmd build --build-system native --build-tests
scripts\build-windows.cmd build --build-system native -c release --product LumiereWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
```

Run the narrowest relevant tests first, then the broader affected test targets. Pull requests should state exactly which builds and tests were run, on which platform, and which checks were not run. A static review or a successful build is not proof that screen capture, voice, accessibility, input injection, or provider behavior is safe on a real Windows desktop.

## Pull requests

- Use a descriptive branch and pull-request title.
- Describe user-visible behavior, privacy/security impact, provider/network impact, and licensing/provenance impact.
- Add or update tests for behavior changes, especially safety gates, provider selection, credential handling, capture scope, and failure paths.
- Keep unrelated refactors and generated-file churn out of the change.
- Do not claim a feature is validated end to end unless that validation actually happened.

## AI-assisted contributions

AI-assisted code, text, tests, and assets must be disclosed in the pull request. The contributor remains responsible for reviewing the result, checking provenance and license compatibility, removing secrets and personal data, and running appropriate tests. AI generation does not make copied or adapted third-party material original.

## Licensing and provenance

Original contributions submitted to Lumière are licensed under the MIT License unless expressly stated otherwise. Copied or adapted third-party material must identify its source and retain its original license and notices. Versailles-derived material remains Apache-2.0; renaming, moving, reformatting, translating, or AI-assisted rewriting does not relicense it. If provenance is uncertain, treat the material as upstream or third-party until it is established. See [LICENSING.md](LICENSING.md) and [ASSET-PROVENANCE.md](ASSET-PROVENANCE.md).
