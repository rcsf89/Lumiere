# Windows SwiftPM: distinguish compiler, runner, and application results

This diagnostic concerns the **test toolchain**, not a change to the application.
Do not interpret a successful syntax check or a generated test module as a
passing test suite.

## Evidence (25 December 2026, Swift 6.4.4, x86-64 Windows)

| Run | Last verified result | Not established |
| --- | --- | --- |
| Isolated session-monitor fixture, default SwiftPM engine | The first attempt lacked a standard C header. A second attempt with explicit Visual C++/Windows SDK includes hit an LLVM VFS assertion during module emission. The plan contained Swift Build's Intermediates.noindex and Xcode compilation define. | Neither repository regression ran. The logged include paths and the assertion do not identify which path triggered it. |
| Direct compiler, standalone session-monitor harness | Compiled and ran 100 synthetic predecessor/successor cycles. See [the ownership note](WINDOWS-SESSION-MONITOR-QA.md). | Not SwiftPM discovery, not a Lumière integration test. |
| New independent arithmetic package, native SwiftPM engine | With the same toolchain, an empty dependency list, fresh process-local QA directories and explicitly supplied Visual C++/SDK includes, the library and Swift Testing test module both compiled. The generated discovery target reached module emission; the frontend's five threads were reported suspended. The probe was stopped there. | No test started. Different input, target and engine: not proof that this option fixes the VFS assertion or the full application build. The reason for suspension is unknown. |

The probe had just one pure function (double an integer) and one test. No
application code, microphone, models, VM or external dependency was used.
Before cleanup, every process was checked against its executable name, PID,
parent PID and the unique diagnostic directory in its command line. Only the
three matching processes (test runner, compiler driver, frontend) were stopped.
No security or installation settings were changed; do not resume suspended
processes or retry the unchanged environment.

## Next discriminating check in an authorised clean Windows QA environment

[Swift 6.4](https://www.swift.org/blog/swift-6.4-released/) made Swift Build
the default. The [SwiftPM 6.4 release notes](https://docs.swift.org/main/documentation/packagemanagerdocs/6.4/)
document an alternative for diagnosing failures: `swift test --build-system native`.
The installed 6.4.4 test runner lists the native engine as deprecated, so this
is a **diagnostic comparison**, not a project default or a long-term remedy.

1. Record the toolchain, SDK and Visual C++ versions and the test source revision.
   Use a fresh, dependency-free fixture, explicit scratch/cache directories and
   the same include list for each engine; do not use the installed application.
2. Run the identical synthetic fixture under each engine in separate clean
   directories. Track manifest, module emission, discovery, link and runner
   completion separately, plus whether an actual test produced a result.
3. If one engine completes, try the two actual monitor regressions with that
   engine in the isolated QA environment. Only their own runner results count.
   A full application build and interactive Windows checks remain separate.
4. If either engine hangs, is suspended, or asserts, preserve scoped diagnostics
   and report it distinctly. The [LLVM VFS implementation](https://llvm.org/doxygen/VirtualFileSystem_8cpp_source.html)
   checks path components during lookup; the message alone does not prove a
   source-code bug, malformed SDK, security policy intervention, or a specific
   path. Redact personal paths before sharing any diagnostic externally.
