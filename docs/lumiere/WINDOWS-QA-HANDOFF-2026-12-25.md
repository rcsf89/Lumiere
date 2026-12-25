# Lumiere: Windows QA handoff
**25 December 2026 (UTC)** | **Status: syntax and source-policy checks passed; compile attempts interrupted; full build and runtime QA pending**

## 1. Confirmed baseline

| Item | Evidence |
| --- | --- |
| Integration snapshot documented here | `2efdcee3d377d66ffb745b4a12eba4493b63d3d2`; not approval to build or run it. Freeze the exact subsequently approved SHA, including this handoff. |
| Latest successful manifest evaluation | Minimal dependency-free control and `269dd4fbb026c636c0793d9b494fd24e22680e54`: both exit 0. `Package.swift` is unchanged through the documented snapshot; this proves manifest evaluation, not compilation. |
| Swift target and build | Swift 6.4.4 (swift-6.4.4-RELEASE), x86_64-unknown-windows-msvc, +assertions |
| Swift Package Manager | Swift 6.4.4 |
| Microsoft prerequisites observed | MSVC 14.44.35207, Windows SDK 10.0.26100.0, C++/WinRT headers and import library |
| Package manifest | 16 targets; zero external package dependencies; `CWinNative` links `wtsapi32`; Windows app, CLI and test targets present. No build or test result follows from this. |
| Swift syntax-only | 90/90 added or modified Swift files (12 added, 78 modified, including `Package.swift`) at `e3bdbc434ff8691a5bc63dcba5619bfb19da5499` relative to `655be52248e287c54aa6a2b97d3a465aab8ab2ad`: individual frontend parse exit 0, no diagnostics. Subsequent commits through the documented snapshot change documentation, scripts or templates, not Swift. This is neither type checking nor native compilation, linking or test execution. |
| Offline script and template checks | 102/102 source-policy assertions (73 packaging, 23 transducer import, 6 Go catalog-copy), three PowerShell scripts parsed, and 55 local GitHub issue-form/PR-template format checks. These are distinct static checks: they do not prove an actual payload, distribution rights, UI rendering on GitHub, provider entitlement or application behavior. See the [change history](alteracoes.md#25122026---public-preview-readiness-and-opencode-go-checks) and [remaining tests](testes-que-faltam-fazer.md). |
| Application compilation | **Not completed.** The latest attempt reached `[22/119] Compiling CWinNative audio.cpp`, then stopped progressing with suspended processes; exit -1 after stopping only that build. Cause undetermined. |
| Swift regression, app execution and installer validation | **Not performed for the integrated revision.** Earlier passing build/test counts are not transferable. |

The earlier host Swift installation lacked `swift.exe`, `swiftc.exe` and `swift-package.exe`. The QA team prepared a separate toolchain copy, not a repair or new system installation. Provenance was checked as follows:

- The original WinGet download came from the official Swift distribution and its installation log recorded successful installer hash verification.
- The cached Swift bootstrapper's Authenticode signature was valid, with Apple Inc. as signer. Its embedded Burn manifest authenticated the SHA-512 hashes and lengths of all 17 relevant cached MSI/CAB payloads.
- The MSI file tables identified the three absent executables. Their original CAB members were extracted with the Windows File Expansion Utility, then checked against the MSI lengths and file hashes. The individual PE files had no Authenticode signature; the verification chain is the signed bundle manifest and verified payloads. No antivirus exemption was created.
- The QA tree contained 2,959 files (5,162,096,286 bytes). The 2,956 copied files matched the existing installation's SHA-256 values and lengths, and the remaining three matched the authenticated payloads. The original installation was unchanged. These observations do not constitute a security certification of every dependency.
- Version checks for the three restored entry points succeeded with exit 0. No application, test suite, or installer was executed during those checks.

For any other Windows environment, use the authorized official distribution and verify its integrity through the documented installation process. Do **not** redistribute this recovered toolchain or its private inventory as an application release.

## 2. Why the two attempted application builds stopped

The first build-only attempt began at 15:53:17 UTC on 25 December, in a fresh detached local checkout of `dad70c0` with no configured remote. It used the authenticated isolated toolchain, process-local environment, native build engine, four jobs, and a scratch directory inside QA.

Executed command (paths redacted):

```text
swift build --build-system native --build-tests --scratch-path <QA-scratch> -j 4
```

Timeline:

- **15:53:19:** SwiftPM acquired its QA scratch lock. The launcher, build command, compiler driver and frontend existed and used the isolated toolchain.
- The frontend command line showed `-frontend -c -primary-file Package.swift`: this was *manifest evaluation*, before any Lumiere source compilation.
- The frontend's measured CPU time held near 6.89 seconds across later observations; no manifest object appeared, scratch contained only its lock and the build log made no further progress.
- Thread inspection reported `WaitReason=Suspended` for several SwiftPM and driver threads and every accessible frontend thread. This is a confirmed suspension/wait state, not evidence identifying which service or policy caused it. No Swift compiler diagnostic was produced.
- **15:57:09:** After the bounded observation period, only the verified QA process tree was stopped. The recorded result was exit -1 after 231.6 seconds. That is a deliberate cancellation, not a normal compiler failure.

The second bounded compile-only attempt used `269dd4f` from 16:18:34 to 16:22:04 UTC. It passed the minimal control and manifest, reached `[22/119] Compiling CWinNative audio.cpp` and stopped progressing. Swift/clang suspension was observed; only the eight processes belonging to that build were terminated. The result was exit -1, not a successful build or proof of a source/compiler error. The narrow Code Integrity, AppLocker and Windows Defender log checks contained no relevant event identifying the cause. See the [separate QA evidence record](WINDOWS-QA-2026-12-25-269dd4f.md) for the details.

No test executable or application was started. No source, registry, system PATH, Defender settings, endpoint policy, CI workflow or VM was modified by either attempt. Do not retry the same build unchanged on the host. A clean, explicitly approved QA environment (or verified resolution of the diagnosed cause) is needed before Gate B can be attempted again.

## 3. Diagnose the suspension without weakening protection

Suspended threads alone do not prove that Microsoft Defender, Smart App Control, another endpoint control, or the execution environment was responsible. Historical Defender event access was denied during the first attempt; the later scoped Code Integrity, AppLocker and Defender queries found no matching evidence identifying the suspension. The cause remains unconfirmed. Keep every protection enabled.

If the owner authorizes a **read-only diagnostic** on the affected Windows environment:

1. Open Windows Security > Virus & threat protection > Protection history. Review entries around 15:53–15:57 and 16:18–16:22 UTC, limited to the Swift/compiler processes and their generated QA artifacts. Do not select Allow, Restore or add an exclusion. Record only the detection/action, time, and the affected executable name or digest.
2. In Event Viewer, inspect existing Applications and Services Logs > Microsoft > Windows > Windows Defender > Operational for relevant events (for example 1116 detection, 1117 action, or 1121 block), and CodeIntegrity > Operational (3077 enforced block, 3076 audit event, correlated 3089 signature information), plus AppLocker > EXE and DLL if present. A matching audit event is not itself proof of a blocked process. Keep unrelated records and paths private. Absence of an event does not rule out a suspension mechanism.
3. If an authorized clean-environment reproduction has an existing process that becomes unresponsive, use Task Manager Details or an already available Microsoft Sysinternals Process Explorer to observe the specific known QA process and thread CPU/wait state without ending unrelated processes, resuming threads, enabling new logging, taking memory dumps or changing protection. Task Manager's wait-chain analyzer cannot inspect a suspended process. Process inspection may need the owner's authorization; do not request credentials or force access.
4. If a security product or policy reports a block, stop and record the reason. Consult the responsible vendor or administrator using verified official documentation. If the cause is unresolved, do not repeat builds on the same host just to see whether protection can be evaded.

Official Microsoft diagnostic guidance:

- [Defender Antivirus event IDs and error codes](https://learn.microsoft.com/en-us/defender-endpoint/troubleshoot-microsoft-defender-antivirus)
- [App Control event IDs](https://learn.microsoft.com/windows/security/application-security/application-control/app-control-for-business/operations/event-id-explanations)
- [App Control troubleshooting](https://learn.microsoft.com/en-us/windows/security/application-security/application-control/app-control-for-business/operations/appcontrol-debugging-and-troubleshooting)
- [AppLocker Event Viewer](https://learn.microsoft.com/en-us/windows/security/application-security/application-control/app-control-for-business/applocker/using-event-viewer-with-applocker)
- [Task Manager process troubleshooting](https://learn.microsoft.com/en-us/troubleshoot/windows-server/support-tools/support-tools-task-manager)
- [Microsoft Process Explorer troubleshooting](https://learn.microsoft.com/en-us/troubleshoot/windows-server/support-tools/troubleshoot-issues-process-explorer)

## 4. Recommended QA sequence (requires owner authorization)

Use a Windows QA environment that the owner explicitly approves, preferably a dedicated clean Windows machine or the previously approved QA VM if the owner elects to reopen it. Do not open the VM, install anything on the host, or start a new build merely because this document exists. Use official Windows and Swift media; leave security settings unchanged. Keep networking disabled during offline tests if the chosen environment supports it, without changing the owner's host network. Make a clean local, isolated checkout of the exact approved SHA; no hardlinks, account credentials, private data, inherited repository remotes, CI, or publication. Record the SHA and tool versions.

**Gate 0 — freeze source and environment.** In the approved local checkout, before creating any build artifacts:

```powershell
git rev-parse --verify HEAD
git status --porcelain=v1 --untracked-files=all --ignored=matching
git diff --check
```

The SHA must exactly match the owner's approved revision, status must be empty (including unexpected ignored files), and diff check must succeed. Use a fresh scratch directory outside that checkout; record the exact revision and securely retain the local logs. If a later revision changes Swift, scripts, templates or the manifest, refresh the corresponding checks rather than assigning the earlier results to new content.

**Prerequisites:** [Swift Windows manual installation guidance](https://www.swift.org/install/windows/manual/), [Swift Windows toolchain layout](https://github.com/swiftlang/swift/blob/main/docs/WindowsToolchain.md), Visual Studio MSVC v143 x64 and a compatible Windows SDK, including C++/WinRT speech synthesis headers and windowsapp.lib. Use Swift 6.4.4 as the established baseline.

All variables below represent approved local QA paths in the selected environment. They are placeholders, not host paths. Use a fresh shell: set PATH and SDKROOT **for that process only**, select the verified Swift executable explicitly and use the existing Visual Studio developer environment. No permanent environment setting or registry change is required. The native SwiftPM build engine matters because the documented 6.4.4 swiftbuild path has previously failed to propagate Windows SDK includes.

### Gate A — tooling and manifest only

```text
<toolchain-bin>\swift.exe --version
<toolchain-bin>\swiftc.exe --version
<toolchain-bin>\swift.exe package --version
<toolchain-bin>\swift.exe package dump-package
```

Expected: correct x64 Windows target, 6.4.4, and the agreed Windows targets and `wtsapi32` link setting; no unexpected dependency or network resolution. Keep logs. If a process is blocked or suspended, stop here and diagnose; do not retry indefinitely.

### Gate B — compile only

In the authorized checkout, activate the existing MSVC developer environment and include the selected SDK's C++/WinRT include directory, then run:

```text
<toolchain-bin>\swift.exe build --build-system native --build-tests --scratch-path <QA-scratch> -j 4
```

No test execution or application launch is implicit in this gate. Monitor real compiler activity and logs; report a blocker immediately. Record exit code, elapsed time, commit, compiler/SDK versions, and first actionable diagnostics. Only a successful exit establishes compilation. Correct source errors separately and review changes before merging.

### Gate C — automated regression tests, separately authorized

After a verified green build and explicit permission, review the selected test targets for real-device or external-service cases; run only the authorized offline/fixture cases on disposable data. Use the exact same checkout, verified toolchain, x64 SDK environment and Gate B scratch directory, with no inherited test binaries. Keep the guest isolated from the owner's desktop, accounts, credentials and network. For the offline regression targets, run separately:

```text
<toolchain-bin>\swift.exe test --build-system native --skip-build --scratch-path <QA-scratch> --filter LumiereCoreTests
<toolchain-bin>\swift.exe test --build-system native --skip-build --scratch-path <QA-scratch> --filter LumierePlatformTests
<toolchain-bin>\swift.exe test --build-system native --skip-build --scratch-path <QA-scratch> --filter LumiereProvidersTests
<toolchain-bin>\swift.exe test --build-system native --skip-build --scratch-path <QA-scratch> --filter LumiereRuntimeTests
<toolchain-bin>\swift.exe test --build-system native --skip-build --scratch-path <QA-scratch> --filter LumiereWindowsTests
```

Verify discovery/nonzero test counts and exit status for each target; stop on failure or a suspended process, record the exact test, passed/failed/skipped counts and any separately authorized exclusions, and do not infer results from earlier revisions. The existing `wordsThatKeepChangingNeverPayForADraft` exclusion is an unresolved historical case; follow the [detailed regression procedure and fixture matrix](QA-WINDOWS-UPSTREAM-2026-12-25.md) for the evidence required before any narrower rerun. Mac-specific tests require separate Mac QA.

Prioritize these acceptance criteria from the current integration round (all still require the appropriate executed QA, beyond syntax/source checks):

- **Input, UI and safety:** plain Enter submits deliberately; Shift+Enter preserves a newline; IME composition and paste are not altered. Reject stale window/focus and invalid wheel actions, incomplete provider plans, and password/consent bypasses. On session lock or cancellation, reject new/stale dispatch and do not restart automatically. Verify only synthetic target effects and counters.
- **Model selection:** local catalogs may be listed without a chosen model; reject hosted aliases, embedding entries, credentials and non-loopback destinations. Local errors must not suggest API credit or silently fall back remotely. Mock Go plan changes, stale catalog IDs, key replacement/origin and rejected/limited entitlement; the catalog is not subscription, quota or billing validation, and the connection check makes no inference or automatic balance fallback.
- **PT-PT speech and routing:** explicit typed conversation with no model produces the PT-PT configuration notice without provider or input dispatch. Preserve deliberate language preference, no automatic PT-BR/EN/cloud substitution, and distinguish absent/eligible/unapproved local speech engines. For synthetic Azure transport, bound each utterance to 12,000 scalars and eight ordered requests, reject excess before sending, stop after cancellation or failure, and reject incomplete PCM rather than joining bytes across segments. Actual recognition, voice quality and billing remain separate.
- **Unavailable functionality:** controller-only wake unit tests are not end-to-end hands-free operation. Windows update schedule remains off by default and the app has no connected feed/downloader/installer workflow; there must be no implicit download, elevation, startup task or inherited Mac opt-in. Do not activate either missing feature to obtain a pass.
- **Packaging and provenance:** the source-policy checks are prerequisites only. Any separately approved packaging QA must verify each required Swift runtime member (swiftCore.dll, Foundation.dll, _FoundationICU.dll) and project licence/notice file (LICENSE, LICENSE-MIT, LICENSING.md, NOTICE) against the explicit manifest and pinned hashes, rejecting missing or unapproved files. See the [runtime licensing gate](windows-runtime-licensing-checklist-2026-12-25.md); the distribution/signing gate has not been cleared.

### Gate D — application smoke test, separately authorized

Only after the compiled revision and authorized regressions pass, separately authorize opening the application on a clean Windows desktop with test-only data and appropriate audio permission. Confirm the composer/focus and keyboard behavior, local no-model notice, PT-PT UI and audible voice, no silent provider/language fallback, local model/network policy, cancelled/failed output recovery, and lock/capture/privacy boundaries against synthetic effects. Real microphones, local model engines, remote provider keys and paid services need their own approved tests; do not call a remote model merely to check a UI label. Never treat a successful mock, catalog lookup or syntax pass as live inference, entitlement, billing or voice proof. Installer/package validation, runtime redistribution rights, signing, update delivery, public source visibility and release publication remain separate gates.

## 5. Private evidence and decisions needed

Keep raw logs, product-cache identifiers, full local paths, command lines, user accounts, security events, and exhaustive binary inventories out of the public repository. Existing private evidence includes the verified toolchain inventory, version-preflight log, manifest control and pinned manifest JSON, both build logs/results, per-file syntax results and static policy/template summaries. Provide only a sanitized technical summary externally.

The owner needs to choose the next Windows QA environment and authorize its opening, if required. Do not repeat the unchanged host build or resume suspended threads. Any further security-event review requires separate scope; use official support to resolve a verified cause, never a workaround. When the environment is ready, authorize each gate at the appropriate scope. No new build, test, application launch, VM, credential or remote-service use, installer, signing, repository visibility change or publication is authorized by this handoff itself.