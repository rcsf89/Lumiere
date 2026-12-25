# Never send an Accessibility request to the current process

## The freeze (19/12/2026)

The app froze during the onboarding “Teste final”, with CPU usage near 0%. Its own window was in front, so the observer requested the AX tree for **its own PID** from a background thread.

An AX request to the current process does not use IPC: HIServices handles it **on the calling thread**. AppKit and SwiftUI ran off the main thread and raised `NSInternalInconsistencyException`. HIServices swallowed the exception, leaving an orphaned SwiftUI graph lock. The main thread waited for it indefinitely. This happens **even without Accessibility permission**; that was established experimentally, not from documentation.

## Rule

Process identity and window-server geometry, never AX, determine whether something belongs to Lumiere (`OwnProcessAccessibility`). See the per-method contract in [`contratos.md`](../contratos.md).

- A snapshot of the app itself is empty, preserving the self-approval block: `snapshot.app` is still Lumiere. Reporting the “last external app” would hide from the gate that focus is on the app's own UI.
- The AX notification observer filters out its own PID.
- **With a target app**, hit testing (`element(at:in:)`) queries only the external PID. Prefer this form.
- **Without a target app**, if any of the app's own windows contains the point, return the app's own surface. Z-order is not reliable: the Dock keeps a full-screen click-through window above normal windows, and a `systemWide` hit test used to pass through it to ours. A documented race remains between reading the window list and hit testing.
- The app's own panels above an external app do not appear in that app's hit test.

`NSApplicationCrashOnExceptions` is enabled so that exceptions caught by AppKit produce a crash with a stack trace instead of leaving inconsistent state. It would not have covered this case: HIServices swallowed the exception.

In tests, the process must call `NSApplication.finishLaunching()` or it will not answer AX requests.
