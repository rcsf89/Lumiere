# Explicit Stop and pending desktop invocations

The old desktop shell admitted a text/voice callback synchronously and ran
its body in an unstructured task. An explicit Stop could finish while the
old callback had not yet entered the lazy actor, even with no assembly
created. That old ticket was still valid (the Windows availability epoch
had not changed), so it could later open a new session. Swift concurrency
does not guarantee execution order; simply asking a Task to cancel is not
a synchronous fence. See [Swift concurrency](https://docs.swift.org/latest/documentation/the-swift-programming-language/concurrency/)
and [Task.cancel()](https://developer.apple.com/documentation/swift/task/cancel%28%29).

The desktop admission now carries a separate immutable Stop epoch. Admitting
an explicit Stop bumps it **synchronously**, invalidating earlier text and
voice admissions, not settings, confirmation, or Stop. It also registers
that interrupt as pending before dispatching its task. New explicit text
and voice requests admitted after Stop wait for every earlier pending
interrupt to finish, rather than running ahead and being interrupted by the
old Stop. A second Stop invalidates requests still waiting from before it.
The existing voice-reservation identity check is preserved, so an older
Stop completion does not clear a later voice reservation.

Waiting releases the admission lock. A continuation has an individual
wait identity and is removed once by cancellation, availability loss,
closing, a later Stop, or completion; it is resumed outside the lock. The
desktop checks the immutable admission again before lazy actor entry, at
the lazy slot, after returning from the slot and when entering the assembly.
Text and voice also repeat the ticket check outside assembly locks after
resume/build awaits. The shell's explicit Stop path remains exempt and
only obtains an existing assembly; it never creates one. No new access,
consent or settings behavior is granted.

This is a pending-start fence, not a transactional revocation of already
started work. It does **not** forcibly cancel actor work that has already
passed a check or reverse a provider/device operation already delivered.
In particular, a race between the last check and a coordinator actor entry
still needs its existing interrupt/boundary checks. The WTS epoch, microphone
latch, assembly lifetime, and interruption implementation are unchanged.
There is no timeout that lets a newer activation overtake an unfinished
Stop; it may wait until completion, closing, availability loss, cancellation
or a later Stop. This is intentionally conservative. Actual interrupt
latency remains to be measured.

Validation on 25 December 2026: 17 new queued-Stop source assertions and
18 existing desktop activation epoch assertions passed; four changed/new
Swift files passed syntax analysis (Swift 6.4.4). Five synthetic regression
tests were added for stop-before-queued-start on an empty slot, multiple
Stops with a newer waiting voice reservation, cancelled wait, duplicate
wait cancellation ownership, and close/availability loss. These Swift
tests have **not** run. No application, VM, full build, or SwiftPM test
execution was attempted.

In authorised Windows QA, use the synthetic fixture first. Gate the
execution of an old text and voice callback before lazy entry, complete
Stop on the empty slot, then release the old callback: no factory or session
should be created. Deliver a new request while Stop is still running and
verify it waits, runs only after the interrupt finishes, and is not
cancelled by the earlier Stop. Repeat with two Stops, cancellation,
lock/unlock and closing; test old work already inside the assembly/actor
separately rather than assuming this queue fence covers it. Verify the
existing settings/confirmation and voice-reservation regressions too.
## Standalone Windows Swift 6.4.4 follow-up

Later on 25 December, one isolated **component** probe compiled and ran.
The pinned source was 3745a5a (the gate and ticket unchanged from 1c13d4a).
The fixture directly extracted the unchanged declarations of
WindowsTrainingAdmission and WindowsLazySessionSlot, omitting only the
unrelated training-presentation enum and its LumiereRuntime import; the
ticket source was copied intact. It linked no application or SessionCoordinator.
The fixture used ordinary integers, synthetic admission tickets and an
in-memory mirror of the desktop epoch; it did not use a microphone,
network, models, real settings, native callbacks or a VM.

The isolated Windows Swift 6.4.4 compiler ran once with Swift language
version 6, parse-as-library, the installed isolated Windows SDK, and the
previously functioning **synthetic QA module cache**, exclusively while
its other user had finished. It exited 0; the standalone executable
then exited 0. No cache content was edited or deleted by hand, no host
security or installation setting was modified. The fixture and outputs
were stored separately.

Verified output: **20 complete cycles of six synthetic scenarios
(120 scenario executions)**:

- An older queued text/voice admission is refused after explicit Stop
  completed, including an empty lazy slot. Settings/confirmation
  reservations are unchanged; a fresh ticket creates exactly one integer
  resource; the old ticket cannot borrow it.
- A later Stop invalidates the first waiting voice admission. A new
  voice waits until both pending Stops finish and their completion
  does not release its newer voice reservation.
- Cancelling a duplicate wait leaves the original intact; cancelling
  the original removes its waiter without consuming the pending Stop.
- A simulated Windows availability fence releases a waiting request;
  returning availability alone does not revive its immutable desktop
  epoch. A fresh epoch can obtain the synthetic resource.
- Closing releases the waiter and denies resource creation. Explicit
  Stop while unavailable remains admitted and uses the existing-resource
  lookup, which creates nothing.
- Racing waiter cancellation against Stop completion leaves no waiter
  behind. Either completion result is allowed in that race, according
  to which operation wins; there was no hang or duplicate resumption observed.

Reproduction evidence (SHA-256 of fixture inputs, without machine-specific
paths):

- Extracted admission/slot: 33a6550b8a319f6a359b9cfd1ff0bf764b2ed8072aae0ba981a4b7c853a499aa
- Exact ticket file: 820cd9522b59ccfe7890c89eb92f521701f0a8adc6e7967ec8faeeff3b6c8a49
- Standalone harness: 23a6f3e6bfae92a5a422add120414d9b1cf7958290e375e194749dd48513e928

This proves compile/type-check and execution of those three isolated
declarations against the synthetic harness in that environment. It does
not establish full-package compilation, execution of the five repository
Swift Testing tests, actual WTS/WM_POWERBROADCAST delivery, integration
with WindowsSessionAssembly or the final coordinator-actor hop, audio
behavior, Stop latency under a real provider, or GUI behavior. The
authorised real QA cases above remain pending.
