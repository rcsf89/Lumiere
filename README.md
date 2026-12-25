# Lumière

A personal assistant for Windows, under development. Priorities: European Portuguese, privacy, voice control, and local models.

## Status

The previous revision passed the Windows build and 4,081 automated tests, with one exclusion. The renaming still requires full regression testing and Windows QA. This development source is intended for code review and explicitly authorized, isolated QA, not a stable release or a validated Windows installer. There is no approved final distribution. GitHub Actions must remain disabled.

Voice status: local Windows WinRT/SAPI `pt-PT` text-to-speech is the local speech output. Dictation currently requires an explicitly enabled remote provider (Azure AI Speech or an OpenAI-compatible transcription endpoint) outside local-only mode; explicitly enabled Azure speech or dictation takes precedence over the local voice or the configured provider's dictation. Local Whisper speech-to-text is not included in the normal build, and its folder/profile controls are hidden or disabled; any stored preference has no effect.

**Not available in the Windows app:** Saying the wake phrase does not start a session. The wake controller has no on-device recognizer connected to it. The app also does not check for, download or install updates automatically. Update staging code exists, but it is not connected to a Windows release feed or installer.

## Documentation

- [Construction plan](docs/lumiere/plano-construcao.md)
- [Windows distribution and QA](docs/lumiere-distribuicao-windows.md)
- [Local models](docs/lumiere-modelos-locais.md)
- [Voice and dictation](docs/lumiere/voz-e-ditado.md)
- [Change history](docs/lumiere/alteracoes.md)
- [Remaining tests](docs/lumiere/testes-que-faltam-fazer.md)
- [Renaming and build steps](docs/lumiere/renomeacao-2026-12-25.md)

## Building on Windows

With the approved toolchain and in an authorized QA environment:

```powershell
scripts\build-windows.cmd build --build-system native --build-tests
scripts\build-windows.cmd build --build-system native -c release --product LumiereWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
```

Windows distribution uses `scripts/package-windows.ps1` and `Lumiere.exe`; do not run or install the version on a personal computer without authorization.

## Community and safety

- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- [Privacy](PRIVACY.md)
- [Agent risk warning](AGENT-RISK.md)
- [Asset provenance](ASSET-PROVENANCE.md)

## Licensing and attribution

Lumière is derived from [graseeel/Versailles](https://github.com/graseeel/Versailles) and the Windows adaptation [PR #406](https://github.com/graseeel/Versailles/pull/406). Upstream code and material remain subject to the Apache License 2.0 in [LICENSE](LICENSE), with attribution in [NOTICE](NOTICE).

Original Lumière additions and modifications, created by or for Rui Ferreira, are licensed under the MIT License in [LICENSE-MIT](LICENSE-MIT), only to the extent of the rights held and the original/separable portions of those contributions. This does not relicense Versailles code or third-party code, including upstream code incorporated later.

In mixed files, upstream portions remain Apache-2.0, and only the original Lumière modifications are MIT-licensed; anyone redistributing them must comply with both licenses. The complete licensing boundary is defined in [LICENSING.md](LICENSING.md). The credits do not represent Lumière's identity or update channel.
