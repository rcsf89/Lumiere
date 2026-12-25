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
