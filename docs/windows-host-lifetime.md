# Win32 host shutdown

Closing the host immediately stops it from accepting new commands. An already accepted native call holds a reference until it returns, even if its callback requests shutdown. No Swift lock is held during the call, and the UI thread does not wait on itself. A callback already in progress may finish; the application does not promise retroactive revocation.

The creation call and the UI thread each own a separate reference to the native engine. Each releases its own reference upon exit. Windows are torn down on the thread that created them; the engine and callback context are destroyed only after both references are released. If initialisation takes more than eight seconds, the host is not returned to the caller. A thread that remains blocked retains its resources; immediate release is not guaranteed in that case. The handle-free path used to query controls beneath the capsule sends a pointer-free message to the instance window and does not change a visible confirmation.

**Pending verification in an isolated Windows VM:** toggle the shortcut and query a point during shutdown; request exit from a callback; simulate slow startup and window creation failure. Check for no late callback with a released context, session-end hang or click-through on a confirmation prompt. Swift ownership tests can run without opening windows, but do not replace this Win32 validation.

## Focus loss during an action

The application distinguishes a stale accessibility tree from loss of the approved field or application. The executor's typed errors `focusMoved` and `appLeftFront` stop the task for safety: no automatic replanning or retry with another destination. The cause could be a person, the application or the system; the signal does not identify who changed focus. Partial effects are still recorded without claiming completion. A control that is merely hidden, reread or no longer present remains subject to the existing re-observation policy. This distinction does not guarantee that focus cannot change between the last observation and a Windows call.
