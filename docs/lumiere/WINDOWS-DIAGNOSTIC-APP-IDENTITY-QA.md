# Windows application identity in local diagnostics

## Finding and correction

Baseline: eab5d92 (diagnostic sources unchanged from 4a2f2e0).

Windows application identities are executable paths: processExecutablePath obtains the full image name through QueryFullProcessImageNameW, and processAppRef places applicationIdentity(ofPath:) in AppRef.bundleID. The identity only replaces the current profile prefix; private project directories, other volumes, network shares and executable names can remain. Four shared coordinator diagnostics (new-item menu unavailable/mismatch and direct-write skipped/start) interpolated that identity. In Windows these lines flow through the session's diagnostics closure, WindowsTrace and StderrLogSink. Its normal credential-shape redaction and escaping do not remove arbitrary private paths. A redirected diagnostic stream can retain them, even though Windows transcript logging is disabled. This is a source/fixture finding, not evidence that such private data was actually logged on any person's computer.

All four lines now use a single presentation-only LoopDiagnostics.applicationLabel. On Windows it returns the positive process ID (pid-1234) or ? for an unknown process; it never falls back to the application name or path. The process ID is a transient diagnostic correlation value, not an anonymous persistent identifier. The actual AppRef identity, application matching, menus, execution, permission handling, confirmation text, provider transport and saved configuration are unchanged. The non-Windows bundle-identifier diagnostic remains unchanged. This mirrors the existing Windows native menu diagnostics' use of numeric PIDs.

Official references:

- [Microsoft Win32 QueryFullProcessImageNameW](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-queryfullprocessimagenamew): the API returns the executable image name, not merely an application label.
- [Microsoft data redaction guidance](https://learn.microsoft.com/en-us/dotnet/core/extensions/data-redaction): identify potentially sensitive fields and protect their values before emitting diagnostic logs. The recommendation is relevant here; no .NET runtime or dependency has been added.
- [Apple OSLogPrivacy](https://developer.apple.com/documentation/os/oslogprivacy): use privacy controls for sensitive diagnostic values. Windows uses a portable stderr sink, not the Apple unified logger, so omitting the path before formatting is the narrow solution.

## Offline evidence

- Six changed/new Swift files parsed successfully with the isolated Windows Swift 6.4.4 frontend.
- Ten static source checks passed: full executable path source, Windows identity mapping and partial profile mask, diagnostic routing and sink behaviour, all four migrated call sites, absence of remaining raw bundle ID interpolation in coordinator diagnostics, Windows positive/unknown PID policy and unchanged non-Windows label. Git diff whitespace check passed.
- A single isolated native Swift 6.4.4 fixture compiled and exited 0 on Windows. The fixture used the extracted actual AppRef, LoopDiagnostics.applicationLabel, LogLevel, Redactor.redact with its existing regex rules, and StderrLogSink.formattedLine/escaping code. It compared the original call-site interpolation with the patched label, without opening stderr or constructing a session. Five synthetic identities (other-volume path with spaces, profile placeholder path, UNC path, simple drive path, and unlabelled string) survived the original formatter and were absent from the patched formatter. Positive PID correlation, unknown/negative process ID, missing identity and the menu-mismatch diagnostic also passed; source identities remained unchanged.
- Added two Windows unit-test declarations (six parameterized identities and unknown/negative/missing identity) and one Windows coordinator mock regression covering direct write and refusal. A conditional non-Windows unit test preserves the original bundle-ID contract. Thirteen existing diagnostic assertions were updated with independently expected platform-specific labels. These repository tests have **not** been run.

## Limits and next QA

No application, VM, real process discovery, credentials, real diagnostic log, user data or network/provider call was accessed by this test. No full package build or integration test has been done. No existing log is read, redacted retroactively, deleted or uploaded by this change.

Run the new unit/mock tests along with the existing direct-writing and menu regressions when the Windows build harness is ready. A controlled dummy application with a synthetic private-looking executable path should emit only PID/unknown in the four diagnostics above. This does not certify all CLI or diagnostic surfaces: the classic CLI currently echoes action/reply text and the explicit local probe/screenshot commands are separate diagnostic outputs. Do not share real logs as proof of this change.
