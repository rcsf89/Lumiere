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
