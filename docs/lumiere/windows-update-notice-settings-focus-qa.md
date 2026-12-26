# Windows QA: update notices and Settings focus

## Update presentation (local only)

The in-memory notice policy is not connected to the app, an update feed, the network,
a timer, an installer or a system notification. It consumes an already evaluated
candidate identity and current activity, and returns display copy only. Opening
details or recovery is not download approval. Unknown activity, dictation, actions
and pending confirmations suppress even recovery notices. A new copy of the same
candidate must respect **Mais tarde**; an explicit visit to Settings may show it
again. A closed or replaced review cannot apply late results to another review.
The default Authenticode verifier, channel policy and staging gates are unchanged.

Run `scripts/tests/fixtures/windows-update-notice.swift` together with
`Sources/LumiereWindows/WindowsUpdateNoticePolicy.swift` as a standalone Swift
executable. The fixture uses synthetic numeric identities and all seven non-idle
combinations. The repository test
`noticeUsesOnlyEvaluatedCandidateAndGrantsNoDownloadApproval` instead feeds the
real manifest evaluator, with its downloader set to nil and its default fail-closed
verifier. An evaluated manifest is not a trusted package. A future host must
invalidate the projection on failed evaluation, re-check activity before drawing,
use a non-activating surface, and keep real download consent separate.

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
