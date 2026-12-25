# Scope of window actions on Windows

## Security contract

The Windows coordinator requires a native window identity for visual actions. A fresh observation can update the position and dimensions of the same window, but cannot adopt another window or application simply because it gained focus. An action's authorization derives from the observation evaluated by the gate, not from a later read of a different application.

- Before each visual action, validate the observed window's context. A quick availability probe that lacks native identity does not replace the actual read.
- Switching applications requires navigation requested by the user and recognized by the local grammar, an explicit mention in the request, or confirmation of the step. Opening/activating an application allows binding to its first verified window; opening a URL in an unidentified default browser does not authorize actions in a different window.
- On Windows, the native identity of the window and its accessibility root accompanies the action in memory only. Position, dimensions, PID and HWND are checked again immediately before keyboard/mouse input and UIA mutations. Mouse positions must also hit the same top-level window; an accessibility identifier from another window is rejected.
- Global media/volume controls requested through the local grammar do not require an application window. Continuous scrolling steps on Windows go through the full gate again.
- Confirmed loss of scope ends the request. It is not treated as an ordinary error that would allow retrying in another application.

## Limits and outstanding validation

These are application-level safeguards, not an operating-system sandbox or access control. Windows may change focus or content, or reuse identifiers, between the last observation and command delivery. A delivered effect may be irreversible. A new window within the same application, a dialog, a window moving during a drag, or an unidentified default browser may require a new explicit request.

Mac retains the previous contract. The classic CLI retains its own window and input boundaries.

Synthetic tests were written for the scope policy and local propagation of identity; they were not run. Before approving use, test the following on isolated Windows: switching between two windows of the same application, switching applications, moving between monitors, explicitly opening a target, dialogs opening automatically, and interruption during typing/dragging. Also verify that no native identifier appears in external requests or persistent logs.
