# Windows session monitor ownership

The session event monitor used to occupy one mutable task slot on the Windows
assembly, shared by asynchronous startup and synchronous retirement. A stop
between the active-boundary check and assignment could miss the late monitor;
a late access could also race with replacement of the slot.

Each session now owns a one-shot monitor slot. The lock serializes registration
and permanent retirement, and only the retired session's handle is cancelled
after the lock has been released. This follows the Swift [concurrency
model](https://docs.swift.org/swift-book/LanguageGuide/Concurrency.html) and
the [task cancellation guidance](https://developer.apple.com/documentation/swift/task/cancel%28%29).
It changes no microphone, storage, network or consent policy.

Validation on 25 December 2026: all three changed/new Swift files parsed with
Swift 6.4.4. A separate Windows executable compiled from the unmodified slot
source and synthetic async streams rejected startup after retirement and
passed 100 predecessor/successor cycles (duplicate start, repeated stop,
cancellation isolation, terminal retirement). It did not launch Lumière.
WindowsSessionMonitorLifetimeTests adds two repository regressions; their
isolated SwiftPM run stopped in the Swift frontend's VFS assertion, before
the suite ran. The full application build, WTS lock/unlock behaviour, and
real session event/volume handling remain to be verified in Windows QA.
