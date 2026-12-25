# Win32 host shutdown

Closing the host immediately stops it from accepting new commands. An already accepted native call holds a reference until it returns, even if its callback requests shutdown. No Swift lock is held during the call, and the UI thread does not wait on itself. A callback already in progress may finish; the application does not promise retroactive revocation.

The creation call and the UI thread each own a separate reference to the native engine. Each releases its own reference upon exit. Windows are torn down on the thread that created them; the engine and callback context are destroyed only after both references are released. If initialisation takes more than eight seconds, the host is not returned to the caller. A thread that remains blocked retains its resources; immediate release is not guaranteed in that case. The handle-free path used to query controls beneath the capsule sends a pointer-free message to the instance window and does not change a visible confirmation.

**Pending verification in an isolated Windows VM:** toggle the shortcut and query a point during shutdown; request exit from a callback; simulate slow startup and window creation failure. Check for no late callback with a released context, session-end hang or click-through on a confirmation prompt. Swift ownership tests can run without opening windows, but do not replace this Win32 validation.

## Focus loss during an action

The application distinguishes a stale accessibility tree from loss of the approved field or application. The executor's typed errors `focusMoved` and `appLeftFront` stop the task for safety: no automatic replanning or retry with another destination. The cause could be a person, the application or the system; the signal does not identify who changed focus. Partial effects are still recorded without claiming completion. A control that is merely hidden, reread or no longer present remains subject to the existing re-observation policy. This distinction does not guarantee that focus cannot change between the last observation and a Windows call.

## Notification-area menu: keyboard, displays and focus

The native tray menu asks Explorer for the screen rectangle of Lumière's icon (window handle and icon ID). It uses that rectangle to place the popup while excluding the icon itself. It falls back to the pointer position if the shell cannot supply usable geometry; if neither position is available, no menu command is dispatched. Dismissing an idle popup returns focus to the notification area only while the host still owns the foreground; selecting an action, switching applications, an open review, a pending confirmation or stopping the host must not force focus back. Repeated invocation posts the benign message recommended for the native menu loop.

Pending in an authorised Windows 11 QA session:

1. Put the mouse on monitor A. Use Win+B, the arrow keys and Shift+F10 to open the Lumière icon's menu on monitor B. Check its position in the main tray and overflow, including a monitor to the left of the primary screen. The mouse must not move.
2. With no pending operation, press Escape; check keyboard navigation remains in the notification area. Open, dismiss and reopen twice. Repeat using the mouse; clicking another application should leave that application active.
3. Select Settings and check its window receives focus. Dismiss a menu while a dummy confirmation is pending; verify no action is approved, no new decision is lost, and the review keeps its own focus.
4. Repeat after an Explorer restart. Check correct menu identity and that no stale command runs if shutdown occurs during tracking.

Microsoft references: [notification icon geometry](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-shell_notifyicongetrect), [notification-area focus](https://learn.microsoft.com/en-us/windows/win32/shell/taskbar), and [popup menu lifetime](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-trackpopupmenu).

## Invocation bar: mixed display scaling

The application opts into per-monitor DPI awareness. The composer can be created on one display and explicitly opened on another whose scale differs. Its first move now rechecks its actual window DPI and updates its layout and its own native fonts. The DPI notification schedules a bottom-centred layout on the composer's own monitor after the native move, rather than nesting window moves or moving the bar to a new foreground application. Changing the display layout or taskbar work area also repositions an already visible composer on its current/nearest monitor, without activating or reopening it. The draft, selection, submission route and capture/confirmation policy are not changed.

Pending tests in an authorised Windows 11 QA session:

1. Use displays at 100% and 175% scaling, including one with a negative horizontal or vertical origin. Open the composer from each display in turn; compare to the operating system text scale, and check the label, edit, both buttons and rounded surface remain aligned.
2. Keep a multi-line unsent draft with an active text selection while changing display scale. Verify that text and selection remain, no command is submitted, and the composer stays bottom-centred on its own display without taking focus from another app. Change the taskbar position/work area and disconnect a secondary display. Check legibility and that the composer moves to available space.
3. Close the composer while a scaling change is in progress. Delayed layout must not reopen it or execute any selection. Repeat opening on each display and inspect GDI font handle counts for leaks; verify the appearance and keyboard shortcuts remain unchanged.

Microsoft references: [High DPI desktop applications](https://learn.microsoft.com/en-us/windows/win32/hidpi/high-dpi-desktop-application-development-on-windows), [WM_DPICHANGED](https://learn.microsoft.com/en-us/windows/desktop/hidpi/wm-dpichanged), [display changes](https://learn.microsoft.com/en-us/windows/win32/gdi/wm-displaychange), [WM_SETTINGCHANGE](https://learn.microsoft.com/en-us/windows/win32/winmsg/wm-settingchange).

## Settings controls in Windows contrast themes

The owner-drawn settings buttons now have a separate contrast-theme painter using paired system button colours. The pressed/hovered state uses the corresponding highlight pair; disabled text uses the system disabled colour. All settings switches, not just the screen-capture consent control, use visible Portuguese state text ("Sim"/"Não") in that mode, including when disabled. A dotted inner focus rectangle distinguishes keyboard focus from hover. Theme changes invalidate the child controls as well as their parent. The normal design, including the gold star, the controls' existing state/consent logic and the privacy defaults, is unchanged. This change addresses the owner-drawn buttons, not full contrast-theme certification of the settings panels, custom provider list or other windows.

Pending tests in an authorised Windows 11 QA session:

1. With the settings window already open, enable light and dark Windows contrast themes (including customised colours). Check each owner-drawn settings button, the provider trigger, disabled controls and the state text on all visible switches. Verify hover and keyboard focus are distinguishable; neither a theme change nor focus should toggle a switch.
2. With dummy data, check the enabled/disabled states of screen-capture consent, key sharing and browser-history switches before and after the theme transition. Verify changing the theme never saves settings, grants consent or submits a provider request. Do not use real account keys.
3. Disable the contrast theme while settings remain open. Check the original dark-style buttons return, the chosen capsule/appearance remains intact and the star is gold in the normal modes.

Microsoft references: [High contrast parameter](https://learn.microsoft.com/en-us/windows/win32/winauto/high-contrast-parameter), [Accessibility best practices](https://learn.microsoft.com/en-us/windows/win32/winauto/accessibility-best-practices), [System colours](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getsyscolor), [System-colour change notifications](https://learn.microsoft.com/en-us/windows/win32/gdi/wm-syscolorchange).

## System sleep and session availability

Windows sleep/hibernate can occur without a WTS lock or disconnect. The native host now handles the suspend and resume power broadcasts using the existing session-availability action (16). On suspend it closes admission before the system goes to sleep and fences the current Swift generation. A WTS connect/unlock message cannot reopen admission while this power-suspension flag remains set. Automatic resume first fences any still-available generation (including a missed suspend notification), then admits future requests only if WTS registration is valid and the current session is confirmed active and unlocked. The subsequent interactive resume notification rechecks availability without forcing a second retirement when already available.

An automatic wake is **not** evidence of a user's presence or consent: the positive availability callback only permits an explicit new request. It cannot itself construct or restart a coordinator, resume the microphone, recreate a capture ticket or restore a pending confirmation. The native power handler delegates to the existing synchronous fence and does not wait for Swift's asynchronous retirement. This does not claim that Windows always delivers every notification or that the suspend callback meets a measured timing budget.

Pending tests in an authorised Windows 11 QA session:

1. With an unsaved dummy request, a pending confirmation or an in-progress dummy navigation operation, suspend/hibernate without first locking. Verify the retired action cannot continue, the old confirmation cannot be approved and the microphone/capture do not restart automatically on wake.
2. Repeat with the screen locked or a disconnected session. On wake the gate must remain unavailable until the existing WTS active/unlocked check succeeds. When unlocked, a fresh explicit request may start a new session; no old state is restored.
3. Exercise automatic wake followed by interactive user input, including a system wake with no earlier suspend notification in a synthetic lifecycle fixture. Verify the initial fence and that a duplicate resume does not retire a freshly admitted session. Check resume with failed or unknown WTS status remains unavailable, and measure the native callback time.
4. Restart Explorer in the same authorised fixture: the existing registered TaskbarCreated broadcast clears icon presence, retries a bounded number of times, re-adds/modifies the same icon and reapplies notification version 4. Check the tray is restored without granting consent or reviving cancelled work.

Microsoft references: [power broadcasts](https://learn.microsoft.com/en-us/windows/win32/power/wm-powerbroadcast), [suspend notification](https://learn.microsoft.com/en-us/windows/win32/power/pbt-apmsuspend), [automatic resume](https://learn.microsoft.com/en-us/windows/win32/power/pbt-apmresumeautomatic), [interactive resume](https://learn.microsoft.com/en-us/windows/win32/power/pbt-apmresumesuspend), [WTS session changes](https://learn.microsoft.com/en-us/windows/win32/termserv/wm-wtssession-change), [taskbar recreation](https://learn.microsoft.com/en-us/windows/win32/shell/taskbar).

## Global invocation shortcut identity

The native application used a numeric hotkey identifier outside the documented application range for RegisterHotKey. It now uses an in-range, host-window-local identifier, with a compile-time guard. No saved shortcut, allowed preset, registration modifier or conflict rollback policy is changed. The WM_HOTKEY route also verifies that the registered virtual key and modifier keys still match the message payload. A disabled or missing registration, a different identifier or a notification for a replaced chord cannot open the composer or an existing keyboard review. The no-repeat registration flag is not a modifier key. A matching notification still uses the original invocation/review path; it is not proof of a physical input source or approval.

Compile-time C++ checks cover the valid identifier, each configured chord, the no-repeat flag, mismatched identifiers/modifiers/keys and the disabled state. These do not prove live registration will succeed, that a conflicting app releases the previous chord or that a stale notification for the exact same re-registered chord is distinguishable.

Pending in an authorised Windows 11 QA session:

1. On a clean fixture, verify the default and alternate presets register and open the composer once when held, and again only on release/repress. Repeat across restart with a saved preference; no shortcut should be registered for the explicit disabled preference.
2. Reserve the proposed replacement chord in a synthetic fixture process, then choose it from Lumière's tray. Verify refusal and previous-chord rollback when still available; if unavailable, the tray remains clickable and the UI reports the failure. Do not claim a registration guarantee.
3. Switch between different chords or disable the shortcut; deliver synthetic stale mismatched hotkey notifications only to the fixture with dummy state. Verify no composer/review opens. A real valid shortcut may still open the existing keyboard review of the same dummy confirmation, but cannot approve it by itself. Verify all existing approval source/id/deadline checks remain in force.
4. Exit the application with a live synthetic registration; verify the icon and the shortcut are released. No shortcut should be active after shutdown.

Microsoft references: [RegisterHotKey](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-registerhotkey), [WM_HOTKEY payload](https://learn.microsoft.com/en-us/windows/win32/inputdev/wm-hotkey), [UnregisterHotKey](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-unregisterhotkey).

## Invocation composer: clipboard rendering and newer drafts

Direct text entry into another application already uses Unicode input rather than saving, emptying or restoring the system clipboard. The composer has a separate local, explicit paste path. It reads a bounded copy of CF_UNICODETEXT while the clipboard is open, releases the memory lock and closes the clipboard; it does not take clipboard ownership or write any format. Besides the original size, newline and Unicode checks, a paste now requires the focused, visible composer and captures both its lifetime generation and its exact draft/selection.

Windows can request delayed rendering from another clipboard-owning window. Sent messages may be processed reentrantly: the composer can close/reopen with the same HWND, the draft may change without an EN_CHANGE notification, or the selection may change. After the clipboard copy is closed, the original composer generation, focus, exact text, selection and edit revision must still match **before** replacement. The paste guard refuses nested clipboard transactions and prevents submission from the same composer while the operation is still being verified; reopening a composer invalidates the old status and submission fence. A nested notification in the original generation is ignored. A separate paste attempted in the newly focused composer while the old transaction still holds the guard is explicitly marked refused for that new draft, without touching the clipboard, so its earlier text cannot be accidentally sent. Escape, Stop, voice controls and the confirmation policy are not changed.

The native edit replacement has no success result. It is still verified against the complete expected text. An unexpected result is never considered a successful paste or allowed to submit unreviewed: rollback is limited to a plausible truncated prefix of our replacement in the same editor lifetime and with no observed competing edit notification. A newer/ambiguous draft is left visible, marked unverified, and must be reviewed or edited before submission. This is not a transactional guarantee against arbitrary third-party mutation during nested native messages, and a delayed renderer may still delay the local UI. No claim is made that rollback preserves native undo history.

Compile-time C++ fixtures cover plausible inserted prefixes and unrelated drafts/invalid selections; the source-only composer tests cover post-copy comparison, the lifetime guard and reentrant-send ordering. These are not live clipboard tests.

Pending in an authorised Windows 11 QA session, with clipboard sharing with the host disabled and only dummy values:

1. Paste ordinary PT-PT Unicode, emoji and multiline CR/LF content at a caret and over a selection, using Ctrl+V, the native context-menu Paste command and Shift+Insert if supported; check the focus/foreground guard does not break these explicit routes. Check length boundaries and malformed/non-terminated/empty text fail without silently submitting, and another process holding the clipboard does not destroy the draft. Copy dummy rich text/files before direct Unicode entry in a dummy target, and verify that the clipboard formats and values remain unchanged.
2. With a synthetic delayed-rendering clipboard owner, change only the selection or the draft (including a multiline WM_SETTEXT), move focus, or close and reopen the same composer while rendering. On return the stale paste must neither overwrite the current draft nor set a status on the new composer. Try nested WM_PASTE and a reentrant submit on the original composer; no second clipboard read or submission should occur. In the reopened composer, type a new dummy draft and explicitly try to paste before the old renderer finishes; the new attempt must be refused and sending that earlier text blocked until an explicit edit or successful paste. The old renderer must not clear the new refusal.
3. Exercise rejected/truncated native replacement with a dummy fixture. Ensure an unambiguous partial prefix restores the previous text and correct selection, uncertain/newer content is not overwritten, and the warning prevents immediate submission until a successful paste or explicit edit. Escaping/closing and Stop must remain usable; measure any delayed-rendering latency rather than claiming the UI is always responsive.

Microsoft references: [GetClipboardData and data ownership](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getclipboarddata), [WM_RENDERFORMAT](https://learn.microsoft.com/en-us/windows/win32/dataxchg/wm-renderformat), [SendMessage and reentrancy](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendmessagew), [EN_CHANGE](https://learn.microsoft.com/en-us/windows/win32/controls/en-change), [EM_REPLACESEL](https://learn.microsoft.com/en-us/windows/win32/controls/em-replacesel), [Unicode input](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-keybdinput).
