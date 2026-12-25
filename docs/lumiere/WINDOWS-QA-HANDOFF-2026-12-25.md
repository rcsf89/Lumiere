# Lumiere: Windows QA handoff
**25 December 2026 (UTC)** | **Status: toolchain and package manifest verified; application build and runtime validation pending**

## 1. Confirmed baseline

| Item | Evidence |
| --- | --- |
| Source revision selected for development QA | `dad70c0592c54033c221e000b8431868cfd79b02` |
| Manifest successfully evaluated | `98d7cf24c9ae33ac6b08043afa00ab5f6f477b6a`; `Package.swift` is unchanged at `dad70c0` |
| Swift target and build | Swift 6.4.4 (swift-6.4.4-RELEASE), x86_64-unknown-windows-msvc, +assertions |
| Swift Package Manager | Swift 6.4.4 |
| Microsoft prerequisites observed | MSVC 14.44.35207, Windows SDK 10.0.26100.0, C++/WinRT headers and import library |
| Package manifest | Exit 0; stderr empty; 16 targets; no external package dependencies; `CWinNative` links `wtsapi32`; Windows app, CLI and test targets present |
| Application compilation | **Not completed.** The compiler never reached application source files. |
| Test execution, app execution and installer validation | **Not performed.** |

The earlier host Swift installation lacked `swift.exe`, `swiftc.exe` and `swift-package.exe`. The QA team prepared a separate toolchain copy, not a repair or new system installation. Provenance was checked as follows:

- The original WinGet download came from the official Swift distribution and its installation log recorded successful installer hash verification.
- The cached Swift bootstrapper's Authenticode signature was valid, with Apple Inc. as signer. Its embedded Burn manifest authenticated the SHA-512 hashes and lengths of all 17 relevant cached MSI/CAB payloads.
- The MSI file tables identified the three absent executables. Their original CAB members were extracted with the Windows File Expansion Utility, then checked against the MSI lengths and file hashes. The individual PE files had no Authenticode signature; the verification chain is the signed bundle manifest and verified payloads. No antivirus exemption was created.
- The QA tree contained 2,959 files (5,162,096,286 bytes). The 2,956 copied files matched the existing installation's SHA-256 values and lengths, and the remaining three matched the authenticated payloads. The original installation was unchanged. These observations do not constitute a security certification of every dependency.
- Version checks for the three restored entry points succeeded with exit 0. No application, test suite, or installer was executed during those checks.

For any other Windows environment, use the authorized official distribution and verify its integrity through the documented installation process. Do **not** redistribute this recovered toolchain or its private inventory as an application release.

## 2. Why the attempted application build stopped

One build-only attempt began at 15:53:17 UTC on 25 December, in a fresh detached local checkout of `dad70c0` with no configured remote. It used the authenticated isolated toolchain, process-local environment, native build engine, four jobs, and a scratch directory inside QA.

Executed command (paths redacted):

```text
swift build --build-system native --build-tests --scratch-path <QA-scratch> -j 4
```

Timeline:

- **15:53:19:** SwiftPM acquired its QA scratch lock. The launcher, build command, compiler driver and frontend existed and used the isolated toolchain.
- The frontend command line showed `-frontend -c -primary-file Package.swift`: this was *manifest evaluation*, before any Lumiere source compilation.
- The frontend's measured CPU time held near 6.89 seconds across later observations; no manifest object appeared, scratch contained only its lock and the build log made no further progress.
- Thread inspection reported `WaitReason=Suspended` for several SwiftPM and driver threads and every accessible frontend thread. This is a confirmed suspension/wait state, not evidence identifying which service or policy caused it. No Swift compiler diagnostic was produced.
- **15:57:09:** After the bounded observation period, only the verified QA process tree was stopped. The recorded result was exit -1 after 231.6 seconds. That is a deliberate cancellation, not a normal compiler failure. No second build was launched.

No test executable or application was started. No source, staging checkout, registry, system PATH, Defender settings, endpoint policy, CI workflow or VM was modified by this attempt. Earlier package manifest evaluation succeeded; no implementation can be declared compiled or tested on the basis of that success.

## 3. Diagnose the suspension without weakening protection

Suspended threads alone do not prove that Microsoft Defender, Smart App Control, another endpoint control, or the execution environment was responsible. Historical Defender event access was denied during the QA attempt, so the cause remains unconfirmed. Keep every protection enabled.

If the owner authorizes a **read-only diagnostic** on the affected Windows environment:

1. Open Windows Security > Virus & threat protection > Protection history. Review entries around 15:53–15:57 UTC, limited to Swift/compiler processes or their generated manifest object. Do not select Allow, Restore or add an exclusion. Record only the detection/action, time, and the affected executable name or digest.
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

After a verified green build and explicit permission, run the regression suite in the isolated QA environment. Use the same reviewed checkout and toolchain. Record passed, failed, excluded and skipped tests; do not infer counts from earlier revisions. Use fixtures and synthetic data; no personal credentials or access to the owner's apps. If any test requires physical or external services, separate it from offline validation.

Prioritize failure-sensitive paths: session lock/unlock microphone fencing; password and consent gates; interrupted/filtered and incomplete provider output; Windows clock preference and invalid wheel distances; UI Automation navigation and stale-window boundaries; wake-controller unit tests (not an end-to-end Windows wake session); local speech engine availability and fail-closed provider routing. Test both supported and absent voice resources.

### Gate D — application smoke test, separately authorized

Use a clean Windows desktop with test-only data and appropriate audio permission. Confirm start/stop, focus and send, PT-PT UI and voice and no silent provider/language fallback, local model and network policy, error recovery, and privacy protections when locking the session. Do not call a paid or remote model without the owner's approval. Installer/package validation, signing, update delivery and publication remain separate gates.

## 5. Private evidence and decisions needed

Keep raw logs, product-cache identifiers, full local paths, command lines, user accounts, security events, and exhaustive binary inventories out of the public repository. Existing private evidence includes the verified toolchain inventory, version-preflight log, package-manifest JSON and stderr, and the build log and result JSON. Provide only a sanitized technical summary externally.

The owner needs to choose the next Windows QA environment and authorize its opening, if required. The owner can separately permit viewing relevant existing Windows security events on the affected host; no password need be sent in chat. If security records show a block, fix the underlying provenance or policy issue through official support, not a workaround. When the environment is ready, authorize each gate at the appropriate scope. No new build, test, application launch, installer or publication is authorized by this handoff itself.