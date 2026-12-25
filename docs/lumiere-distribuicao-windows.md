# Lumière for Windows: distribution and acceptance criteria

**Status:** packaging proposal reviewed by reading the code. No build, installation, execution, signing or publication took place. The package this script is designed to produce is **for local validation only**, not a release.

## What changes

- The version and full approved commit are explicit (`-Version`, `-ExpectedCommit`); the script does not inherit a version tag from the original project. The display name becomes Lumière. The shipped executable uses the ASCII name `Lumiere.exe` and the Swift target becomes `LumiereWinApp`.
- No parameters select staging/output folders or skip compilation. The packager deletes no folders. Each attempt creates `.build/lumiere-dist/run-<identificador>/stage`, `out` and a fresh SwiftPM workspace rooted in the repository. It checks path components and rejects reparse points (including junctions) in the checked folders. SwiftPM receives this fresh location explicitly and cannot reuse previous build outputs. Failed attempts may leave diagnostic files. Cleanup is the operator's responsibility; **never point these paths at personal data**.
- Preparation assumes a local source copy and a clean, trusted x64 build image with just one relevant version of each Swift and MSVC component. Do not install tools on the personal PC to verify this document. A missing dependency must stop the process, not launch an installer to fetch it from the Internet.
- The official MSVC utility reads the PE import list directly. Windows API contracts are not distributable files. Known system DLLs must exist on the build OS; all other declared direct and transitive imports must resolve in the selected runtime directories. Same-name copies with different content cause failure. This analysis **does not cover dynamically loaded libraries or prove compatibility with other Windows versions**.
- The executable header must specify x64, PE32+ and the graphical subsystem. Only explicitly listed items enter the installer: executable, resolved libraries, icon, both project licences (`LICENSE` and `LICENSE-MIT`), `LICENSING.md` (licensing boundary), `NOTICE` and manifest. The distribution includes `payload-manifest.json` with sizes, SHA-256 values, version and source revision; the manifest does not include its own hash. The installer checksum is written separately. A revision alone does not establish a clean tree. At build/packaging boundaries the script verifies the approved SHA and rejects changes, untracked and ignored files outside .build. See the [provenance procedure](lumiere/qa-build-proveniencia.md) for limitations and independent comparison.
- Installation is per-user, requires no elevation, offers European Portuguese and English and does not launch the app by default. The QA channel does not write or delete startup entries. It accepts only fresh installation to its own directory `%LOCALAPPDATA%\Programs\Lumiere-QA` and refuses an existing folder, redirected destination or different path; no in-place updates. It has a distinct identity and the mutex name follows the executable name. This **does not guarantee restricted app permissions** or runtime isolation from the original project's settings.
- A hash delivered through the same channel as the executable detects only accidental changes; it **does not authenticate the publisher**. No signing, updater, release URL or public channel. The artefact name includes `unsigned-dev`.
- Validated paths protect against mistakes and pre-existing links. They are not a security boundary between malicious users writing concurrently to the same folder. Use a private local workspace per run. Do not create candidates in synced or shared folders.

## Binary distribution licensing gate (not cleared)

The local QA packaging policy requires the repository's exact licence and attribution texts, with their names, sizes and hashes in the payload inventory. This does not establish redistribution terms for the runtime DLLs. The copied Swift 6.4.4 QA runtime contains `swiftCore.dll`, `Foundation.dll` and `_FoundationICU.dll`; no standalone licence, copyright or third-party notice files were located by filename in the copied runtime, toolchain or SDK directories. This is a limited inventory finding, not a finding about embedded notices or absence of obligations. Do not invent notices or assume that provenance hashes establish licensing clearance.

See the [version-specific Windows runtime licensing checklist](lumiere/windows-runtime-licensing-checklist-2026-12-25.md) for verified official references and remaining evidence.

Before distributing any installer or portable folder, obtain the authoritative version-matched redistribution terms and notices for the exact Swift/Foundation/ICU and Microsoft VC runtime members and any other bundled component. Review their provenance and terms, and explicitly add the approved notice files by exact name to staging, the independent verifier's allowed/required inventory, the payload manifest and the installer/uninstall inventory; test missing, altered and extra files. Until that is done, binary distribution is blocked; local QA is not a release and the recovered QA toolchain itself must not be redistributed.

## Future validation plan (not executed)

After Rui expressly authorises building, use disposable Windows 11 x64 without personal accounts, with a copy of the approved revision and pinned tools from official sources. Do not use certificates, credentials, real audio or real screen captures in these tests.

| Scenario | Pass criterion |
|---|---|
| Arbitrary destination arguments or invalid version | Refusal before building. No external files created, changed or deleted. |
| .build reached through a junction, existing staging folder, missing DLL or two different same-name DLLs | Packaging stops. It neither reuses the destination nor assumes an unknown DLL exists on the OS. |
| Executable with a different architecture or subsystem | No installer is created. Keep the error for diagnosis; do not bypass the test. |
| Valid artefact | Independently recalculate installer checksum and hashes of every installed item and compare them with the manifest. |
| Installation without SDK/Swift/MSVC in a second VM under a non-admin account | No elevation, downloads, autostart, app launch or interference with the original project. Check shortcuts, PT-PT language and offline behaviour. |
| Update and removal | QA refuses installation over an existing version and leaves startup entries unchanged. Confirm uninstall removes only this package's recorded files and retains dummy data/settings and credentials. No recursive cleanup. Update and migration stay blocked until the [recovery and distribution gate](lumiere/qa-recuperacao-atualizacao.md). |
| Matrix | Clean-install Windows 11 x64 with QA refusal of in-place updates, PT-PT and EN settings. Windows ARM64 emulation requires separate tests and is not confirmed supported. No native ARM64 executable. |

Before recommending distribution: independent review, provenance and licence inventory of every DLL, a pinned build image, Authenticode-signed executable/installer with timestamps, publisher verification on Windows, and publication of the checksum through a trusted channel. No automation was enabled or modified.
