# Hold-to-talk and request correction: local QA

## Correct a running request (connected)

Send the replacement through the existing invocation surface. The shared coordinator cancels the previous root at admission and awaits that root's exit before starting replacement work. The root watchdog may abandon a non-cooperative child; awaiting the root does not guarantee that an executor or provider call already dispatched has ended. The old generation cannot dispatch a queued step after a correction; the coordinator rechecks cancellation and generation after a delayed observer and at executor handoff. A completed step is not undone, nor can this fence recall a native operation or provider request already handed off. A late executor result is audit evidence, not progress for the replacement.

During a pending confirmation, unrelated corrective text is a new request, **not an approval**. A delayed answer is tied to both its live original question and the generation that received it. The original declined step is recorded in its session journal without an old step-finished event in the replacement or a blocking audit on its root.

The four Swift regressions in `QueuedCorrectionTests.swift` use a fake gate, observer, executor, overlay and router. They cover A/B/C with B waiting at a non-cooperative gate or confirmation, a stale observer returning at the dispatch boundary, and a late executor result from an already handed-off action. For the confirmation scenario, approving B's stale card must not approve C's new card. The ordinary Stop, typed/voice paths and confirmation policies remain in force. The shared coordinator affects all platforms; run these tests and the existing coordinator suites on a build-capable host before deployment.

## Hold-to-talk (testable component, not a feature switch)

The existing Windows shell uses `WM_HOTKEY` for invocation, which has no paired release or hardware provenance. Existing voice activation can start recognition before release. Do **not** substitute a hotkey toggle, call `startListening` on key-down, or expose a non-working setting. There is no new keyboard hook or microphone registration in this change.

`Sources/CWinNative/lumiere_hold_to_talk.h` owns at most 160,000 mono 16 kHz signed 16-bit samples (320,000 bytes), in process memory, for less than ten seconds. Buffered samples are wiped on cancellation, overflow, completion or destruction. There is no file, logger, recognizer, provider or transmission API. Only a genuine, matching, unmodified release can expose a non-empty buffer to an explicit synchronous consumer. Event provenance is a **host precondition**, not something this component can ascertain. This does not erase external capture buffers or reclaim data a later consumer has already accepted.

A future, separately tested adapter must:

1. Offer a default-off, focus-scoped, explicitly labelled hold control with trusted press AND release provenance. Reject repeat, modifiers/AltGr, wrong target, IME composition, unverified focus or input source. Keep a press token across callbacks; a lost release may conservatively require the control to be rearmed by a physical up.
2. Own capture, timer and serialized reducer dispatch. Reject an unknown format or use a tested local-only conversion to the declared format. A Stop, focus/session loss, shutdown, revocation or conflicting confirmation closes capture and invalidates the epoch immediately; an independent timer handles a stuck key. Reject late chunks by token. No streaming STT, model invocation or indexing on hold.
3. At release, recheck native foreground and the existing Stop/training/session admission ticket before handing bytes to an authorized one-shot consumer. A correct physical event alone is not consent to an external provider or to an action. Do not retain borrowed sample pointers. Test the whole chain before claiming user-facing PTT.

### Fixture

From a Visual Studio Developer Command Prompt at the checkout root, build `Tests\Fixtures\hold_to_talk_fixture.cpp` with `cl /std:c++17 /EHsc /W4 /WX` and direct outputs to a scratch directory. Execute only the resulting fixture. It uses synthetic samples/events/timestamps; it never uses the microphone or keyboard. Cases include admission, repeat/AltGr/injected events, token/epoch changes, cancel, expiry, backwards time, empty and oversized input, exact bounds and one-shot release. Real hardware, Windows event provenance, STT and application/package startup are not validated by this fixture.
