# Windows QA: update notices and Settings focus

## Update presentation (local only)

Open **Definições** explicitly and read the native status text in the system panel.
In this QA build it reports that no signed channel is configured and that no check
was made. This is not an "up to date" result. The control is not a button; opening,
closing or saving Settings must not start a check, transfer, installer or timer.
Check that Narrator reads it and that it does not overlap the microphone control
or the permission badges at 100%, 150% and 200% DPI.

The update engine owns the notice policy. A metadata-only parse can be used for
local diagnostics; it can never create a remote transfer approval or a notice.
A reviewable candidate needs an independently configured verifier for a detached
release signature over the exact manifest bytes, a matching channel/publisher
policy, an available package verifier and a downloader. No production release
channel or manifest verifier is bundled. The payload must still pass its own size,
digest and pinned-publisher Authenticode checks; manifest trust is not payload trust.

Unknown activity, dictation, actions and pending confirmations suppress notices.
Explicit review is not consent to transfer. A transfer requires separate consent
on the still-open, idle review; closing it, observing busy/unknown activity, or
withdrawing/replacing the candidate invalidates its token. **Mais tarde** survives an identical
refresh. A rejected or superseding manifest withdraws the previous candidate;
late review callbacks cannot modify another candidate. A remote approval is bound
to its full identity, expires after five minutes and is consumed before staging.
There is no background notification surface, automatic download, installer launch
or elevation in this QA integration.

Run `scripts/tests/fixtures/windows-update-notice.swift` together with
`Sources/LumiereWindows/WindowsUpdateNoticePolicy.swift` as a standalone Swift
executable. The fixture uses synthetic numeric identities and all seven non-idle
combinations. The repository test
`noticeUsesOnlyEvaluatedCandidateAndGrantsNoDownloadApproval` instead feeds the
real manifest evaluator with no downloader and the fail-closed verifier.
`authenticatedNoticeFollowsEngineLifecycleWithoutTransfer` injects a fixture
matching exact bytes (not a signature implementation) and a downloader that fails
the test if called. It exercises busy states, deferral, tamper rejection,
withdrawal, stale results and revocation without contacting a release service.
`downloadApprovalExpiresAtTheDeadlineAndCannotCrossCandidates` tests the exact
deadline using monotonic instants without waiting five minutes. A future live
presentation must re-check activity before drawing, avoid activating the window
and keep review separate from transfer approval.

## Settings checks

Run `pwsh -NoProfile -File scripts/tests/lumiere-settings-focus.Tests.ps1`. These
assertions inspect native source and Swift ticket routing; they are not Win32 UI
automation. The Settings request now carries its originating foreground identity
and ticket across asynchronous form construction. If another application or a
confirmation takes over, discard the presentation instead of taking focus back.
Native lock/disconnect/suspend invalidates both a queued request and one already
being presented. Unlock never renews it. A newer tray request or Settings close
also retires that generation; recheck it after reentrant window operations and
use non-activating show calls before final foreground activation.
The standalone C++ fixture `scripts/tests/fixtures/lumiere-settings-presentation.cpp`
includes the production ticket helper `Sources/CWinNative/lumiere_settings_presentation.h`;
it executes lock/unlock, queued replies, duplicate, replacement and close cases
without using Win32.

The provider selector returns keyboard focus to its trigger only when Settings is
still foreground. Escape follows the same close path as the Close button.

On a clean Windows desktop, still verify:

1. Cold start from a normal, hidden and minimised launcher. No Settings flash at
   start. Open explicitly from the tray by keyboard, including repeated requests.
   Alt+Tab while the form is preparing; the new foreground must keep its focus.
   Lock/unlock during preparation, while opening, and while the tray menu is
   displayed; a stale outstanding request must not open Settings. Close an
   existing Settings window during preparation, then wait for the late reply.
   Request again explicitly and confirm that the fresh request still opens.
2. Open and dismiss the provider menu with Enter, Escape and the pointer. Tab /
   Shift+Tab must continue from its trigger. Alt+Tab while the menu is open;
   no delayed refocus. Confirm Escape closes the menu before the Settings window.
   Check Cancel, Close and Alt+F4, including opening during a confirmation.
3. In Narrator, inspect names, roles, active control, tab order and status changes.
   In high contrast, verify actual legibility, focus rings and selection. With
   reduced motion enabled, verify transitions and no flash at 100/150/200% DPI.
   A source pass does not certify any of these observations.
4. An optional private replay of the last response is not implemented here. Do not
   introduce a transcript cache or cloud speech as a side effect of this QA.
