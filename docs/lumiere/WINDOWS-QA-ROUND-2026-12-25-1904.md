# Windows reliability and QA round — 25 December 2026

**Work period: 19:04–19:19 UTC. Status: local candidate only; application build and runtime acceptance pending.**

This is the consolidated record of the 13 commits in
`9cd6653e655ed578cbc4a7d95f63a1666db71ab2..fe1cdbb50fdd3916d170828bc60c75bff8595cbe`.
The first commit was recorded at 19:06:54 UTC, the last at 19:19:37 UTC.
Eleven commits change implementation; two record diagnostic evidence.
The range changes 23 files. The application remains European Portuguese,
documentation remains English, and the original gold-star identity, local-only
default, explicit consent and capture/session boundaries are retained.

The range does **not** establish a complete build, passing repository tests,
device-level voice quality, GUI acceptance, security certification, packaging
approval or a release. The candidate was neither pushed, merged to main nor published.
No application or VM was opened, and no application was installed. The previous
[Windows QA handoff](WINDOWS-QA-HANDOFF-2026-12-25.md) keeps the earlier
toolchain evidence and the build/run authorisation gates; its older revision
and result totals are not claimed for this candidate.

## 1. Integrated changes and evidence

Counts below belong to the named change or fixture, not a cumulative test
measurement. Repeated regression assertions and compiler runs are not new
independent tests. Native C++ `/Zs` checks analyse translation units without
producing a complete application or linking it; Swift frontend parse does not
type-check or run a test suite. UI checks are the implementing worker's
recorded source-invariant and syntax results, not observed window behaviour.

| Commit | Change and scope | Verified during development | Outstanding acceptance |
| --- | --- | --- | --- |
| `3a901ec` | WASAPI output starts only after actual PCM has been queued. Empty writes do not start playback; stop discards any unplayed priming packet. | Eight render-start source assertions; complete edited C++ file accepted by clang-cl syntax-only with the Windows SDK. [Check](../../scripts/tests/lumiere-wasapi-render-start.Tests.ps1) | First short word, long multi-packet reply, cancel before and during initial playback. Test start-up glitches acoustically; no prior audible failure was demonstrated. |
| `bc29b0a` | Tray popup follows the notification icon's screen coordinates and only returns keyboard focus when safe. | Worker reports 10 source invariants and MSVC/clang-cl syntax-only exit 0. [Host-lifetime note](../windows-host-lifetime.md) | Win+B/Shift+F10, keyboard/mouse dismiss, negative-coordinate monitor, Explorer restart, dummy review/confirmation and shutdown; no focus stealing. |
| `7812196` | Native render drain returns an explicit completed/stopped/error result; endpoint failure or an undrained timeout no longer marks playback complete. Cleanup closes the endpoint and resets the echo reference on failure. | Ten new drain source assertions plus previous render-start checks; C++ syntax-only and WindowsAudio.swift parse exit 0. [Check](../../scripts/tests/lumiere-wasapi-render-drain.Tests.ps1) | Remove a test USB output during the final audio parcel, retain the written reply, do not advance the failed speech segment, and let a subsequent explicit reply use the current default device. No silent replay of old audio or promise of seamless hot switching. |
| `58c2865` | The Windows event monitor belongs to its session. Terminal retirement and registration are serialised; a late predecessor cannot stop a successor. | Three Swift files parsed; exact standalone monitor source compiled and ran 100 synthetic predecessor/successor cycles. Two repository regressions added but not executed (SwiftPM VFS assertion). [Ownership note](WINDOWS-SESSION-MONITOR-QA.md) | Run both repository monitor regressions, then real repeated Stop/new requests with lock/unlock and session event/volume handling in approved QA. |
| `f7add0f` | The composer relayouts and rebuilds native fonts using its actual window DPI and stays on its own monitor/work area. | Worker reports 13 source invariants and MSVC/clang-cl syntax-only exit 0. [Host-lifetime note](../windows-host-lifetime.md) | Use 100%/175% scaling and negative monitor origins; preserve unsent multiline draft/selection through changing scale, taskbar work area and unplug; close during delayed layout and check GDI leaks. |
| `e3795a1` | Microphone packet gaps after a first valid packet and missing data without SILENT abort capture instead of splicing or fabricating speech. The retry message is PT-PT. | Ten new capture source assertions, seven compile-time flag cases, previous render checks; clang-cl syntax-only and WindowsAudio.swift parse exit 0. [Check](../../scripts/tests/lumiere-wasapi-capture-continuity.Tests.ps1) | Inject a discontinuity in a controlled capture, preserve valid silence, stop the failing recognition generation, repeat explicitly; assess genuine-device false positives and PT-PT recognition. The patch cannot retract a transcript already emitted from earlier valid packets. |
| `cdc0331` | Owner-drawn settings buttons respect Windows system contrast colours, visible switch states and keyboard focus; normal styling is preserved. | Worker reports 14 source invariants and MSVC/clang-cl syntax-only exit 0. [Host-lifetime note](../windows-host-lifetime.md) | Toggle light/dark/custom contrast themes while settings are open, inspect enabled/disabled/focus states, restore normal appearance and confirm changes never toggle or save consent. This is not a full contrast-theme certification of the UI. |
| `f611682` | Documentation-only SwiftPM diagnostic distinguishes runner discovery from compiler progress. | Default-engine fixture failed first on a C header and then on a VFS assertion; an independent native-engine arithmetic fixture compiled library and test module but suspended during discovery emission. No test ran in either SwiftPM attempt. [Diagnostic](WINDOWS-SWIFTPM-DIAGNOSTIC.md) | Identical dependency-free fixture under both engines in a new authorised QA environment; distinguish manifest, compilation, discovery, link and runner. Do not retry the unchanged environment or infer the cause of suspension. |
| `ae60ab7` | One monotonic 45-second polling budget covers WinRT synthesis and all stream reads; stop/expiry discards decoded PCM before publishing. The exact PT-PT voice selection is unchanged. | Nine new deadline source assertions plus previous audio regression checks; WinRT C++20 translation unit accepted by clang-cl syntax-only with C++/WinRT SDK headers. [Check](../../scripts/tests/lumiere-winrt-speech-deadline.Tests.ps1) | Cancel during synthesis/read and confirm no late PCM; test selected voice becoming unavailable, no wrong-accent/cloud fallback, and readable written reply. Synchronous COM calls cannot be guaranteed to obey a wall-clock deadline; automatic mode may still try classic SAPI with its own deadline. |
| `98df116` | Configuration and onboarding reads distinguish absence from locking, corruption or incompatibility; a rejected settings save does not replace existing provider state or grant new consent. | Five changed/new Swift files parsed; worker reports 12 source-policy checks. Three repository regressions added but not executed; initial standalone Foundation probe was suspended before an executable was produced. [Recovery note](WINDOWS-LOCAL-STATE-RECOVERY.md) | First run absent file, then locked/empty/truncated/wrong-type/future-version synthetic file; verify original bytes preserved, no new consent or configuration saved, explicit revocation still applies, recovery succeeds after valid state is restored. |
| `875d57d` | Native suspend/hibernate fences the GUI session; resume rechecks WTS state and permits only future explicit requests, not automatic restart. | Worker reports 17 source invariants and MSVC/clang-cl syntax-only exit 0; independent static review was favourable with limits. [Host-lifetime note](../windows-host-lifetime.md) | Physical sleep/resume of isolated QA with dummy pending action/confirmation, lock/disconnect, automatic plus interactive resume, duplicate/missed notification fixtures. No proof of every broadcast being delivered; classic CLI is outside this GUI fence and the pre-existing late-admission race needs further review. |
| `05378d4` | SSE parser bounds the complete data-field buffer including appended LF delimiters, preventing empty fields from bypassing the event-size budget. Existing stream and transport policies remain unchanged. | Both Swift files parsed; exact parser source with minimal stand-in error type compiled and ran three synthetic fixture groups. Three repository regressions added but not executed; no network used. [SSE note](WINDOWS-LOCAL-MODEL-SSE-QA.md) | Run SSEParserTests and OpenAICompatibleGeneratorTests; separately authorised local fixture stream verifies over-limit refusal, explicit completion, multiline/UTF-8 parsing and Stop, with no remote fallback. Real Ollama/LM Studio verification remains separate. |
| `fe1cdbb` | Documentation-only follow-up: successful isolated local-state helper probe. | Exact LocalStateRead.swift compiled and ran six fixture cases, including a real unshared file and a directory at the file path; fixture data only. [Recovery note](WINDOWS-LOCAL-STATE-RECOVERY.md) | The full configuration decoders, repository tests, and application settings save still require QA; this small success does not erase the earlier suspension. |

An independent source review of the range through `ae60ab7` did not identify
a critical new regression. This is not an exhaustive audit of the final
range or an application-level pass.

## 2. What genuinely executed

- **Session-monitor unit harness:** compiled from the exact unmodified monitor
  slot source and synthetic async streams. It actually ran 100 cycles
  exercising duplicate start, repeated stop, predecessor/successor
  cancellation isolation and terminal retirement. This was not the actual
  Windows session-event loop, SwiftPM discovery or repository test target.
- **SSE unit harness:** compiled from exact updated parser source with a
  minimal stand-in decoding error type. It ran three fixture groups: empty
  fields growing past a bounded event; exact UTF-8/overflow/reset/terminator
  cases; empty/multiline/comment/CRLF and split-byte parsing. No model server
  or transport was started.
- **Local-state helper harness:** exact helper compiled and ran six synthetic
  cases. It exercised absence, a locked file, a directory at the target, an
  existing readable file and empty data without accessing an individual's
  configuration. This was not a full providers/onboarding test.
- **Compiler and source checks:** recorded per change above. The audio checks
  are source checks and compiler-evaluated flags, not audible playback or
  recognition. The earlier full build and the historical 4,081 test count
  are not transferable.
- **Blocked SwiftPM/compile evidence:** the pure Swift monitor fixture did
  not run its two repository regressions; the native-engine diagnostic
  package compiled modules but did not complete discovery. The initial
  Foundation read probe also suspended. Only the identified owned processes
  were stopped; no security settings were changed and the cause remains
  unconfirmed. Keep these records distinct from compilation/test success.

The eight added Swift repository test declarations in the round (two monitor,
three state, three SSE) are pending execution. No new test count is reported for
the application or combined repository suites.

## 3. Source-of-truth check: public Windows upstream

The public Windows [PR #406](https://github.com/graseeel/Versailles/pull/406)
is still open and unmerged, with head
`e26d6d30863adabc04348743d7370d3e45b1336e` and last reported update
25 December at 04:14:05 UTC. The public fork's
[Windows branch comparison](https://github.com/danjour/Versailles/compare/e26d6d3...feat/windows-port)
returned **identical: zero ahead, zero behind, zero changed files** against
that head. The existing read-only upstream checkout matched that full SHA.
The original project's main branch is divergent; its changes are not a
new Windows revision. There is therefore no new Windows upstream change to
integrate from this check. See the [earlier selective upstream review](UPSTREAM-WINDOWS-2026-12-25.md).
No private repository fetch, push, publication or upstream code copy was
needed.

## 4. Recommended real verification order — owner authorisation required

1. **First next action:** obtain authorisation for the clean Windows QA
   environment and freeze the exact approved SHA; run Gate 0/A of the
   [Windows QA handoff](WINDOWS-QA-HANDOFF-2026-12-25.md). In that separate
   environment use the same dependency-free fixture to compare SwiftPM
   engines, per the [diagnostic](WINDOWS-SWIFTPM-DIAGNOSTIC.md). If
   blocked, stop and preserve scope-specific evidence. Do not repeat the
   unmodified host build or resume suspended threads. No change to system
   protections.
2. After tooling is confirmed, separately authorise Gate B compilation
   and Gate C offline fixture regression execution. Check the exact revision,
   test discovery and per-target results (Core, Platform, Providers,
   Runtime, Windows); prioritise the eight new monitor/state/SSE regressions
   and the existing audio, input, session/capture and provider-stream
   protections. A successful isolated helper does not waive these gates.
3. **First actual application scenario after green offline gates:** open
   the clean local-only profile with no selected model, credentials,
   history/capture consent or network dependency; enter a dummy request
   using the native composer and verify the PT-PT no-model notice, no
   microphone opening, no provider send or sensitive input action. Check
   Enter, Shift+Enter, Stop and a new explicit request. This validates the
   safest real user entry point before introducing devices or consent.
4. Proceed to the tray, mixed-DPI and contrast cases, then dummy pending
   action/confirmation and sleep/lock/resume GUI cases. Test settings state
   preservation using disposable fixture files. All real GUI checks remain
   pending. Record actual observed effects, not only successful callbacks.
5. For the first separately authorised physical voice case, select an
   installed known PT-PT local voice and play a short synthetic phrase.
   Compare first word and tail, stop mid-playback, remove the disposable
   test output device and then make a new explicit request. Verify written
   text remains available. Next evaluate clean PT-PT microphone speech,
   real interruptions and capture gaps in a controlled fixture. Do not
   enable an unapproved local engine, acquire model weights, use remote
   voices or make provider calls to complete the test.
6. Only with separate permission, use the local fixture server to exercise
   bounded SSE and then actual selected Ollama/LM Studio models; assess
   privacy, transport and networking independently. Packaging, notice/
   runtime redistribution rights, installer signing, public source
   visibility, wake and update activation remain separate unresolved
   gates.

Primary Microsoft references for the audio contracts:
[render start](https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudioclient-start),
[render buffering](https://learn.microsoft.com/en-us/windows/win32/coreaudio/rendering-a-stream),
[endpoint failure recovery](https://learn.microsoft.com/en-us/windows/win32/coreaudio/recovering-from-an-invalid-device-error),
[padding](https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudioclient-getcurrentpadding),
[capture flags](https://learn.microsoft.com/en-us/windows/win32/api/audioclient/ne-audioclient-_audclnt_bufferflags),
[capture buffers](https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudiocaptureclient-getbuffer),
[WinRT read operations](https://learn.microsoft.com/en-us/uwp/api/windows.storage.streams.datareader.loadasync) and
[async cancellation](https://learn.microsoft.com/en-us/archive/msdn-magazine/2018/june/c-effective-async-with-coroutines-and-c-winrt).

The [change history](alteracoes.md), [outstanding-tests register](testes-que-faltam-fazer.md)
and [upstream regression matrix](QA-WINDOWS-UPSTREAM-2026-12-25.md) provide
the baseline context. This note does not authorise VM opening, new compilation,
application execution, hardware access, credentials, network calls, distribution
or changes to main.

## Addendum: desktop activation admission — 19:24 UTC

Integrated follow-up revision 0f32dc4 (outside the original range above):
see the [activation-epoch QA note](WINDOWS-ACTIVATION-EPOCH-QA.md). An
immutable desktop admission ticket now survives the lazy actor hop; the
Windows text/voice entry points independently retain their own availability
epoch across resume, coordinator creation and final selection, rather than
accepting a successor merely because the desktop unlocked. Voice toggle
stops its original coordinator. Settings/confirmation callbacks repeat
admission checks on entry, and settings presentation checks again after
awaiting state. Independent source review confirmed those guards and the
lock ordering; no full internal settings/confirmation transaction fence is
claimed.

Five changed/new Swift files parsed with Swift 6.4.4 and all 18
[activation source assertions](../../scripts/tests/lumiere-activation-epoch.Tests.ps1)
passed; three repository regression declarations were added but not
executed. That makes eleven added Swift regressions pending execution for
this round and its follow-up, not eleven tests passed. No SwiftPM run,
complete build, app or VM execution occurred for this follow-up.

In Gate B/C and subsequent approved GUI QA, include the delayed ticket
and real suspend/lock/unlock cases in the linked note. The check rejects
revoked work before lazy factory entry; a factory already begun cannot
be recalled atomically. Explicit Stop still does not create resources;
Stop before another queued start, Stop/reload within the same availability
epoch, already-running settings/confirmation work, and late microphone
relatch remain independent cases. Closing rejects still-pending admissions,
but already-started work is retired by shutdown. No prior authorisation
gate is waived.

## Addendum: explicit Stop and local catalogues - 19:32-19:44 UTC

This second follow-up covers the exact local range
`14d006faa785072ca99ca025b37f40a49813947b..4a2f2e0c9162a3389353af548713439c98fd4376`.
The first four commits reach `1d046e87f1a710e2cc87fd69ad66fff0c8f53062`;
the fifth records separately completed component-probe evidence.

| Commit | Change or reviewed proposal | Evidence and limits |
| --- | --- | --- |
| `d2c7643` | Jarvis identified the useful possibility of keeping a local model resident to reduce some repeated-turn latency. The proposed fixed Ollama `keep_alive` and LM Studio `ttl` overrides were deliberately not integrated: they could displace operator-chosen memory/eviction policy, installed endpoint compatibility is unverified, and first-token or memory improvement was not measured. | Patch applicability and official documentation reviewed; no runtime or configuration change. Server defaults are preserved. Consider only an explicit, bounded, version-verified local-only preference in future, with measured TTFT and RAM/VRAM tradeoffs. [Residency review](WINDOWS-LOCAL-MODEL-RESIDENCY-REVIEW.md) |
| `1c13d4a` | Explicit Stop now synchronously invalidates earlier queued text/voice admissions and makes fresh admissions wait for earlier pending Stops. This addresses the pending-start gap noted in the preceding addendum. The independent availability epoch, settings/confirmation policy and newer voice-reservation ownership remain intact; Stop does not create an assembly. | 17 new [queued-Stop source assertions](../../scripts/tests/lumiere-queued-stop.Tests.ps1), 18 repeated [activation assertions](../../scripts/tests/lumiere-activation-epoch.Tests.ps1) and four Swift frontend parses passed. Independent review was favourable for the pending-start fence; five added repository Swift tests have not run. Not transactional revocation: already-started effects and the final coordinator-actor hop still require their guards and runtime QA. [Stop QA](WINDOWS-QUEUED-STOP-QA.md) |
| `3745a5a` | Preserve literal non-Gemini catalogue IDs such as `models/demo:latest` rather than collapsing them into `demo:latest`; only Gemini resource names strip the prefix. This avoids identity/metadata aliasing. | Two Swift files parsed; an isolated executable compiled the original/corrected parser sections and ran three synthetic fixture groups, reproducing the baseline collision and checking exact namespaces, native tags, arrays and Gemini behaviours. Three new repository regressions are pending, not passed. [ID QA](WINDOWS-LOCAL-MODEL-CATALOG-IDS-QA.md) |
| `1d046e8` | Local catalogue diagnostics use the recognised entry type, not its literal name. Distinguish no response, HTTP status, malformed data, empty list, selected-but-unadvertised/ineligible and selected-advertised states without guessing model availability or generation. Preserve the actual successful fallback endpoint/status. | Two Swift files parsed; the isolated diagnostic executable ran three fixture groups: six status cases (including reproduced alias HTTP 402 misclassification), four network/error cases, four catalogue states. An initial baseline accent assertion failed due to PowerShell extraction changing UTF-8 bytes; the original Git blob was verified and read directly before the corrected probe exited 0. This was a fixture extraction issue, not an observed app failure. Three new repository regressions, plus the updated existing fallback assertion, remain unexecuted. [Diagnostic QA](WINDOWS-LOCAL-MODEL-CATALOG-DIAGNOSTICS-QA.md) |
| `4a2f2e0` | Documentation-only follow-up: successful direct Windows component probe of the admission, lazy slot and exact immutable ticket (source pinned at `3745a5a`, unchanged from `1c13d4a`). | Swift 6.4.4 compilation/type-check and standalone execution exited 0: 20 cycles of six synthetic scenarios (120 scenario executions), covering stale/fresh starts, multiple Stops, voice reservations, cancellation, availability loss, close and a completion/cancellation race. The harness directly extracted the component declarations, not the application or actual SessionCoordinator, native WTS/power events or device interactions. It does not establish Stop latency or execution of the five repository tests. [Component-probe record and fixture hashes](WINDOWS-QUEUED-STOP-QA.md) |

Keep the prior [activation-epoch QA](WINDOWS-ACTIVATION-EPOCH-QA.md) and
[Windows handoff](WINDOWS-QA-HANDOFF-2026-12-25.md) gates. The second follow-up's
five Stop and two groups of three catalogue regressions are **added test
declarations, not repository test successes**; the repeated static assertions
and synthetic component runs must not be aggregated as application tests.
No repository suite, model server, provider request, VM or application was
run for this follow-up.

**Next QA priorities:** after authorised clean compilation, run the real
offline Stop/admission and ModelListingTests regressions. Delay an old
text/voice callback before actor entry, complete Stop on an empty slot,
then release it; check a fresh admission waits for outstanding interrupts
and succeeds only after completion. Include two Stops, cancellation,
lock/unlock, closing, exact model selection with colliding IDs, renamed
local presets, and mocked empty/error/fallback catalogue responses. The
first approved GUI smoke case remains a typed request in a local-only
no-model profile. Actual actor/provider timing, WTS/power delivery,
audio/capture and real Ollama/LM Studio compatibility remain separate
authorised trials. Do not warm, load, evict or retain models on the
operator's behalf merely to validate the residency proposal.

## Addendum: diagnostic privacy and local fallback - 19:45-19:55 UTC

Final review of the local range
`4a2f2e0c9162a3389353af548713439c98fd4376..0fd73dbe21d41cccd02fdf96bc4171c45812438f`:

| Commit | Change and verified evidence |
| --- | --- |
| `eab5d92` | Documentation-only integration of the preceding addendum. No additional application or test result. |
| `629face` | Four shared coordinator diagnostic messages no longer format the Windows executable identity, which can include private paths outside the masked profile. They use a positive process ID or an unknown marker; matching, execution and non-Windows bundle IDs remain unchanged. Six Swift files parsed and ten static checks passed. An isolated native Swift fixture using the actual formatting/redaction code compiled and ran with exit 0, reproduced five synthetic identities in the baseline output and confirmed they were absent from the patched output. Positive, unknown, negative and missing PID cases were also checked. This is not evidence that personal paths had been logged on anyone's computer. Three Windows regression declarations and one conditional non-Windows declaration were added; 13 existing expectations were updated. None of those repository tests ran. [Diagnostic identity QA](WINDOWS-DIAGNOSTIC-APP-IDENTITY-QA.md) |
| `0fd73db` | The existing Ollama `/api/tags` fallback is selected by validated local server kind, not provider alias. A recognised renamed Ollama may use the existing once-only 404 fallback on its keyless numeric loopback origin; an LM Studio alias named ollama cannot inherit it. Eight source-policy assertions and two Swift parses passed. Two additional MockHTTPTransport repository regressions were added but not executed; no actual server or remote route was accessed. [Catalogue diagnostics and fallback QA](WINDOWS-LOCAL-MODEL-CATALOG-DIAGNOSTICS-QA.md) |

Independent static review of `ae60ab7..629face` found no new critical
issue within the reviewed scope and identified the literal-alias fallback
defect corrected in `0fd73db`. This is not certification of every
diagnostic/CLI surface or the final application. An executable PID is a
transient correlation value, not permanent anonymisation. No existing
personal logs were read, deleted or redacted retroactively. No model,
credential, network, application, VM or full repository suite was used in
this review.

After the authorised clean build, run the new identity and existing
direct-writing/menu regressions with synthetic paths, and the new local
fallback MockHTTPTransport cases (renamed Ollama, native 404, differently
typed alias, keyed/non-loopback rejection). Confirm only PID/unknown
appears in the four affected messages of a dummy Windows fixture; no
private logs should be shared to demonstrate it. Maintain the prior
[Windows QA handoff](WINDOWS-QA-HANDOFF-2026-12-25.md), including the explicit
typed no-model smoke case as the first actual GUI scenario after offline
gates. The isolated formatter and previous native probes are distinct
from repository test execution and must not be added together as an
application test count. No prior authorisation gate is waived.

## Addendum: diagnostic record control characters - 20:14 and 20:39 UTC

- `98a3646` escapes C0/C1 terminal controls and Unicode line/paragraph
  separators in both diagnostic fields, retaining the existing redaction
  order, literal escape handling and ordinary Unicode. A direct native
  Swift 6.4.4 formatter fixture reproduced the baseline controls and
  checked all 67 scalar values in the specified ranges, individually and
  combined. Two Swift files parsed and ten static assertions passed;
  two added repository regressions remain unexecuted.
  [Control-character QA](WINDOWS-DIAGNOSTIC-CONTROL-ESCAPES-QA.md).
- `3808a86` extends the same formatter to the exact 12 Unicode
  Bidi_Control scalars without escaping ordinary RTL letters or join
  controls. A second direct native fixture reproduced the baseline and
  verified visible escape bytes for all 12 controls; eight neighbouring
  non-Bidi_Control scalars, Portuguese/Hebrew/Arabic text and emoji were
  preserved. Two Swift files parsed; two added repository regressions
  remain unexecuted. [Bidirectional-control QA](WINDOWS-DIAGNOSTIC-BIDI-CONTROLS-QA.md).

Both standalone probes compiled and exited 0 using synthetic inputs, not
real logs, provider metadata, credentials, the application or a VM.
Neither is a full package test or evidence of actual terminal rendering.
After the authorised build, run the four new repository regressions and,
if separately approved, a dummy terminal/log-reader case; do not share
personal logs. Diagnostics bypassing this sink, arbitrary private text,
natural RTL ordering and confusable characters remain outside these
specific corrections. No prior QA or authorisation gate is waived.

## Addendum: invocation shortcut and dormant speech ABI - 20:52-20:53 UTC

Local range `456b7a7b48743084d28167706f6e06b8fd73e478..0ee3a701c1cff0c4914b6bf08f22d7662c530acb`.

- `fe80c6f` uses a valid application-range Win32 hotkey identifier and
  checks that the current registration, virtual key and modifiers match
  the WM_HOTKEY payload. A stale mismatched chord, disabled or missing
  registration cannot reopen the composer/review; saved choices and
  approval boundaries are unchanged. Worker-recorded evidence: eight
  C++ compiler-evaluated assertions, 12 source checks and MSVC/clang-cl
  syntax-only exit 0. No actual shortcut was registered or exercised.
  [Host-lifetime and hotkey QA](../windows-host-lifetime.md).
- `0ee3a70` corrects a C++20 char8_t incompatibility in the disabled
  Whisper branch: a static Portuguese UTF-8 prompt is passed through
  the C API's const-char boundary without changing its spelling,
  lifetime or language/approval policies. The extracted baseline
  assignment failed a minimal C++20 declaration fixture; the corrected
  expression compiled with all 70 code-unit assertions (including NUL).
  Six source assertions passed on rerun and the full default refusal
  stub passed C++20 syntax-only analysis using the installed Windows SDK.
  The optional enabled translation unit was not compiled or linked with
  the actual upstream SDK. No dependencies or weights were obtained.
  [Whisper prompt ABI QA](WINDOWS-WHISPER-PROMPT-ABI-QA.md).

The separate public ABI review found no further unequivocal source
incompatibility: the [Whisper v1.7.6 pin](https://github.com/ggml-org/whisper.cpp/compare/a8d002cfd879315632a579e73f0148d06959de36...v1.7.6)
and [Sherpa v1.12.37 pin](https://github.com/k2-fsa/sherpa-onnx/compare/932f9164ec942b0dc7599cc2aa11499b76cf74bd...v1.12.37)
matched their public tags exactly (identical, zero ahead/behind).
The consulted [Whisper header](https://github.com/ggml-org/whisper.cpp/blob/v1.7.6/include/whisper.h),
[GGML declarations](https://github.com/ggml-org/whisper.cpp/blob/v1.7.6/ggml/include/ggml.h)
and [Sherpa C API](https://github.com/k2-fsa/sherpa-onnx/blob/v1.12.37/sherpa-onnx/c-api/c-api.h)
are consistent with the reviewed context/stream/result ownership,
configured model fields and callback declarations after the prompt fix.
The documented future Whisper CNG link dependency (bcrypt) still applies.
This is a source review, not binary ABI validation or security approval,
and neither engine is enabled by it.

After authorised clean compilation and offline regressions, test the
default, alternate, conflicting, disabled and stale hotkey cases in a
disposable Windows GUI; a hotkey must not approve a confirmation. With
separate approval and genuinely reviewed/provisioned speech dependencies,
compile/link the enabled optional branch, test pin mismatch/refusal,
cancellation, model limits and representative PT-PT utterances with the
approved engine. Language preference is not measured recognition quality.
No actual hotkeys, models, application, VM or new third-party SDK were
used in this review; no earlier authorisation gate is waived.

## Addendum: invocation composer clipboard lifetime - 21:01 UTC

Local range `16116c190a83fe6afd8ac247356642ce627ce884..78e7d7ac2a8f4a93e9f0eab5f8e6732416d31714`.

- `0ab71a1` (worker revision 83aed3d) ties an explicit local paste to
  the original focused composer, lifetime generation, exact draft and
  selection, with a second check after delayed clipboard rendering
  completes. Nested operations and reentrant submission are fenced.
  A partial replacement is verified; rollback is limited to a plausible
  truncated prefix in the same editor lifetime, while an ambiguous
  newer draft is left visible and unverified. Worker-recorded evidence:
  five C++ static_assert fixtures, 20 source checks, MSVC and clang-cl
  syntax-only success and Swift frontend parse of the updated policy
  test source. No live clipboard operation was tested.
- `78e7d7a` (worker revision 6a94555) follows the independent review's
  discovery of a new-generation edge: a separate explicit paste in a
  reopened, focused composer while an older clipboard transaction
  still holds the guard is now refused for that new draft without
  another clipboard read. The earlier renderer cannot clear that
  refusal, and submission stays blocked until a fresh edit or
  verified paste. Ten additional source checks passed; the same five
  compile-time fixtures were reevaluated, and MSVC/clang-cl syntax-only
  checks passed. Independent review was favourable after this
  follow-up. The repeated assertions are not new independent tests.

The [composer clipboard QA](../windows-host-lifetime.md) describes the
ordinary, delayed-rendering, changed-selection, close/reopen, nested and
partial-replacement cases. In a separately authorised Windows GUI fixture
with host clipboard sharing disabled, use only dummy data and verify
those cases, Stop/Escape, direct Unicode entry and preservation of
clipboard formats. No paste transaction, latency, native undo retention
or arbitrary third-party mutation guarantee is established.
No real clipboard contents, application or VM were opened in this round;
repository execution and physical validation remain pending.

## Addendum: UI Automation enumeration and WinEvent lifetime - 21:10-21:19 UTC

Local range `e2d9b9aba3e891a99c610f8308542eeb4994b5be..870a3286cc7ab002817df20a3f4a8fbedcdcead0`.

- `bab3766` rechecks the existing UI Automation visit, emitted-node
  and deadline budgets before first-child/next-sibling/deferred-page
  calls and after recursion, marking partial results truncated without
  widening target scope. Evidence: five C++ constexpr assertions,
  13 integrated [walk-budget source checks](../../scripts/tests/lumiere-uia-walk-budget.Tests.ps1),
  five separately verified exact invariants and MSVC/clang-cl
  syntax-only success. The 600 ms visible-page deadline is a scheduling
  limit, not a hard end-to-end timeout: an in-flight COM request and
  other phases can exceed it. Microsoft's documented UI Automation 2
  default connection and transaction timeouts are two and twenty
  seconds respectively, not this application's measured latency.
- `870a328` gives the WinEvent caller and installing worker independent
  ownership of retained callback state. Stop closes admission first,
  signals a persistent event, avoids self-join, and may return while
  an already-admitted callback finishes safely; the worker cleans up
  its own hooks/entries before releasing ownership. Swift handles
  termination before handle publication and discards late events.
  The [pure C++ fixture](../../scripts/tests/fixtures/lumiere-winevent-lifetime.cpp)
  actually ran and reported 13 ownership/lifetime checks; 17
  [source assertions](../../scripts/tests/lumiere-winevent-lifetime.Tests.ps1)
  were rerun, four exact comparisons verified, C++ syntax and Swift
  frontend parse passed. Independent review was favourable. These are
  not live WinEvent hooks, UIA calls or Swift/native interop tests;
  the five-second stop wait does not bound an indefinitely blocked
  worker's total lifetime.

Both detailed test plans are in the
[host-lifetime QA note](../windows-host-lifetime.md). After the authorised
clean build and offline regressions, use only an isolated synthetic
provider/target: take a normal responsive snapshot, delay a child or
sibling request beyond the page deadline, and repeat with a normal
target immediately after. Compare provider enumeration counts, visited
and emitted nodes and the truncated flag; record elapsed request time
and Stop responsiveness separately from these counts. Check that the
front end remains usable, no stale or mis-scoped snapshot/callback
reaches a replacement request, no duplicate watcher survives normal
completion, and delayed startup/stop and in-flight callbacks release
context exactly once without self-join. These are pending acceptance
criteria, not measured behaviour. A stalled provider cannot always
be interrupted, and an already-admitted callback may finish safely.
No real target, hook/interop session, application or VM was opened;
no earlier authorisation gate is waived.


## Addendum: fail closed on ambiguous Visual Studio installations

The isolated correction `1ce3566` (parent `88f3118`) requires exactly
one recognised Visual Studio 2022 x64 setup among the known installation
layouts before creating staging or starting a compiler. The sole setup
must be one the unchanged standalone build wrapper can select. Previously
independent edition priorities could select different installations for
the compiler and CRT. The actual
[synthetic resolver matrix](../../scripts/tests/lumiere-packaging-vs-roots.Tests.ps1)
passed all 256 presence/absence combinations in PowerShell 7.7 and
Windows PowerShell 5.1: five single supported layouts selected,
251 other layouts refused. The existing packaging source-policy checks
also passed in both shells. See the
[provenance and remaining limits](qa-build-proveniencia.md#windows-packager-visual-studio-selection).

Fresh SHA-256 and size comparisons matched all three runtime DLL records
in the existing isolated Swift 6.4.4 QA tree. Those records document
copies from the installed Swift tree, not direct verification of each
DLL against publisher packages or a staged payload for this revision.
The new guard assumes the selected image remains unchanged; it does not
pin MSVC, Windows SDK or Swift compiler/SDK/runtime versions, prove
CRT compatibility across every component, or clear the runtime licence
and notice requirements. The independent verification and binary
distribution gates remain mandatory. No compiler, vcvars setup,
installer, application or VM was run during this check; no new
candidate payload exists as a result of it.

## Addendum: reject ambiguous local Swift discovery before packaging

At `25f76a2` the Swift packaging preflight counted runtime directories but not local compiler or SDK candidates. A single runtime with two eligible compilers or two SDKs could pass that check; the standalone wrapper sets its selection for every match. With no local toolchain tree, the wrapper also has a `PATH`/`SDKROOT` route that does not tie those inputs to the staged runtime. These are source-level counterexamples; no such package was observed.

The unsigned QA packager now requires exactly one local marker per family before staging. The standalone wrapper is unchanged. The [selector fixture](../../scripts/tests/lumiere-packaging-swift-roots.Tests.ps1) passed in PowerShell 7 and Windows PowerShell 5.1: 27 synthetic compiler/SDK/runtime inventories (one accepted, 26 refused), plus 20 marker/path checks. Mocked probes test resolver decisions; they are not real tool discovery or a compiler/installer run. See the [provenance gate](qa-build-proveniencia.md#windows-packager-local-swift-discovery) for the remaining version, byte provenance, trusted environment and licensing requirements.
