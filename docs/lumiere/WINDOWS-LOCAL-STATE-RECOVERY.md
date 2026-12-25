# Preserve unreadable local state

Previously a Windows settings save could replace an existing, corrupt or
unsupported providers file with a default configuration: the load error was
discarded before applying the settings draft. The shared configuration and
onboarding stores also queried existence before reading. Foundation's
[fileExists(atPath:) guidance](https://developer.apple.com/documentation/foundation/filemanager/fileexists%28atpath%3A%29)
says that failure to determine existence need not mean a path is absent, and
recommends attempting the operation and handling its error.

Use a direct read and accept only Foundation's missing-file error as absence.
The [Foundation Windows read implementation](https://github.com/swiftlang/swift-foundation/blob/main/Sources/FoundationEssentials/Data/Data%2BReading.swift)
and [Windows error mapping](https://github.com/swiftlang/swift-foundation/blob/main/Sources/FoundationEssentials/Error/CocoaError%2BFilePath.swift)
distinguish missing-path errors from access and sharing failures (see
[Microsoft system error codes](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--0-499-)).
These are source references, not verification of the bytes of a particular
installed Foundation binary.

The Windows settings write now stops the old session and refuses to replace
unreadable, corrupt or future-version provider data. Existing explicit
revocation still takes effect before the check. Ordinary preferences,
provider changes and newly requested consent are not applied by this rejected
save. No automatic backup or repair is performed, nor is the original content
included in the message. An operator can restore a valid configuration before
trying the settings save again. A genuinely absent file still permits the
initial local-only configuration. The existing atomic writer and the
runtime's fail-closed read defaults are unchanged.

Validation on 25 December 2026: all five changed/new Swift files passed
syntax analysis (Swift 6.4.4); twelve source-policy assertions checked
missing-only handling, strict decode, startup defaults, and save/refusal
ordering. The new LocalStateReadTests suite covers missing errors, permission
and locking errors, an empty payload, absent file and parent directory,
wrong-type path, truncated content and unsupported schema. These are added
regressions, not executed tests. A separate minimal Windows Foundation
read probe was attempted, but the owned compiler and frontend became
suspended before producing an executable. Only those two processes were
terminated; no cause was established. No application, VM or full build ran.


Follow-up on 25 December: the exact LocalStateRead.swift helper compiled with
Swift 6.4.4 in a separate minimal executable, reusing the original cache
path of the successful isolated monitor probe. Exit 0: six synthetic
cases passed. Foundation distinguished a missing file and parent directory
from a real file held open without sharing and a directory at the file path;
an existing readable file returned its original bytes and injected empty
data stayed present. The test only touched its own fixture directory.
No configuration belonging to a person was accessed. The initial suspended
probe remains recorded above; the full configuration decoders, repository
suite and application settings save were not executed by either probe.

Real Windows QA:
- First run without providers.json: saving the local-only settings creates a
  configuration.
- Synthetic locked, empty, truncated or future-version providers.json: saving
  produces the preservation message; bytes remain unchanged, no new
  configuration or consent is saved. Verify unlock and successful retry of a
  readable, valid file.
- Run LocalStateReadTests and the existing Configuration and Onboarding suites
  using synthetic fixtures, not a person's real configuration or credentials.
