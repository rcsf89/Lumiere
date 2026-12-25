# Desktop invocation admission across availability fences

The native callback previously recorded a desktop epoch, checked it before
and after obtaining the lazy session, and then invoked an asynchronous
closure without carrying the epoch to the assembly. A lock/resume between
the last check and entry to that closure could allow the old text/voice
invocation to sample the new assembly epoch. A second window existed after
ensureSession: a new coordinator could be selected by the old invocation.

The desktop admission now carries an immutable ticket through the lazy
actor and to the text/voice entry points. The slot rejects an old or closed
reservation before it reads or creates a resource. The assembly samples its
own availability epoch **before** consulting the ticket's issuer. These
are different counters; they are never compared numerically. A ticket
from an old desktop epoch cannot gain authority merely because the desktop
is now available. If a fence crosses the checks, the independently sampled
assembly epoch is stale. The mirror validator runs outside assembly locks,
so the mirror-to-assembly fence does not deadlock against validation.

The text/voice paths retain that assembly epoch while resuming explicit
activation, allocating/claiming a coordinator and selecting the exact
coordinator after the asynchronous build. The voice toggle keeps that epoch
and stops the same coordinator, not one looked up after its asynchronous
state query. Direct CLI invocations still enter explicitly without a desktop
ticket, but also retain their own assembly epoch. The existing per-session
boundaries and capture/confirmation checks remain intact.

This is not a new permission, a system-level suspend guarantee, or a claim
that already delivered effects can be recalled. The lazy actor validates
pending work on entry, but a factory that has already begun before the
fence cannot be undone atomically; the post-factory admission check and
assembly fence still refuse the stale action. The existing explicit Stop
path remains available without creating resources; a stop-before-another-
queued-start is independent of this availability-epoch fix. Settings and
confirmation callbacks also repeat the check on entry; settings presentation
checks again after reading its state. This is not a transaction fence for
their internal asynchronous bodies: persistence/confirmation semantics are
unchanged. Closing rejects still-pending admissions; retirement of work
that already started remains the shutdown path. Stop/reload within the same
availability epoch and the existing post-race microphone relatch are not
changed by this work.

Validation on 25 December 2026: 18 source-policy assertions passed in
scripts/tests/lumiere-activation-epoch.Tests.ps1; five changed/new Swift
files were parsed with Swift 6.4.4. Three new synthetic repository tests
exercise an old queued ticket for each real operation, a fresh ticket,
close while a ticket is pending, and Stop without a resource. The tests have
not run; no SwiftPM build or application/VM execution was attempted.

In a clean authorised Windows QA fixture, deliberately pause a dummy
invocation immediately before lazy actor entry, immediately before assembly
entry and after its coordinator build; run lock/unlock or suspend/resume and
then deliver it. Verify the stale ticket does not create resources when
already revoked at actor entry, open a microphone, submit text or bind to
the new coordinator. Verify a fresh post-resume invocation succeeds and
the voice toggle cannot stop a later coordinator. Also check close while
queued, explicit Stop while unavailable (no factory), and Stop before a
different queued start independently. Use synthetic data and mocked providers;
do not infer results from source checks alone.
