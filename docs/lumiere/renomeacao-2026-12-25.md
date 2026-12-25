# Project-wide rename — 25/12/2026

Baseline: `2dd9b49d3120b7d450191c1d09147016403b799b` (a successful build and 4,081 tests were reported before this change). The product is now named Lumière; ASCII identifiers use `Lumiere` / `lumiere` / `LUMIERE`.

- The Swift modules, directories, suites, errors, C/C++ symbols, headers, window classes, CLI and application name were renamed together. The development executable is `LumiereWinApp.exe`; the installer still distributes `Lumiere.exe`. CLI: `lumiere-win`; MCP: `lumiere-mcp`.
- Namespaces, preference keys, bundle IDs, services, logs and configuration constants now use the new identity. Do not copy preferences or credentials from the previous product; settings whose keys used the old name may revert to their defaults. Windows credentials already stored in `dev.lumiere.secrets` and folders already identified as Lumiere are unchanged. Check persistence when upgrading a QA installation.
- Inherited release channels refer only to `rcsf89/Lumiere`. This does not enable GitHub Actions, publish a release or allow automatic installation without the required checks. Do not assume a release is available.
- Windows gold star 07 was retained. The Mac/SVG resources and installer metadata were updated without using the original logo. The binary DS_Store file was regenerated with the packages pinned in the project, not by replacing raw bytes.
- The license, NOTICE, upstream attribution and necessary provenance references in historical reports remain intact. Executable and suite names in those reports describe the previous build, not the new one.

## Build and validate (handoff to the other model)

1. Update the working copy to this rename revision. Do not mix in old `.build` artifacts; use a fresh build directory. All imports, targets and test filters have new names.
2. `scripts\build-windows.cmd build --build-system native --build-tests`
3. Test `LumiereCoreTests`, `LumierePlatformTests`, `LumiereProvidersTests`, `LumiereRuntimeTests` and `LumiereWindowsTests`; document any exclusions. Pay particular attention to wake-word variants, window names, paths, preferences and the instance mutex. Check the regression previously excluded.
4. Build `--product LumiereWinApp`, prepare the installer with `scripts/package-windows.ps1` and confirm that the distributed file is `Lumiere.exe`. Validate the interface, audio and PT-PT speech in the authorized configuration. The static Sherpa dependency and model weights still await approval/review; do not enable a silent fallback.
5. Check that the installer resources, logs, messages, binary and application interface no longer use the previous brand. The license and legal attribution must remain present.

The application was neither built nor run in this round; the previous report's counts do not validate the rename. No personal data, existing installation or user key was changed.

## Checks performed

- SwiftPM `dump-package`, run with the project's Windows wrapper, recognized the Lumiere package and all renamed Windows targets and products. The product was not built. Running Swift directly without initializing MSVC could not find stdlib.h; the wrapper supplied the correct configuration.
- Inventory: 1,467 baseline files plus this report; no path contains the old brand. No occurrences in code modules, tests, scripts, resources, tools, benchmarks or the workflow. The exceptions are NOTICE, README credits and provenance/history documents.
- LICENSE, NOTICE and the Windows AppIcon.ico were checked byte for byte against the original copy. A JSONL file with 262 entries was validated. DS_Store and ICNS resources were reopened in their respective format readers.
- Close any previous QA instance before the next installation: the mutex and class names have changed.
