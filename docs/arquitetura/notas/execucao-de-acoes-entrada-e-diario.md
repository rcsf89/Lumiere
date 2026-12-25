# Action execution, synthetic input, and journal

## Executor (`Sources/LumiereRuntime/Execution/`, portable)

- A single primary click prefers an accessibility action (`AXPress` by default) when the element declares it. If the element does not offer it or refuses, the executor clicks the center of the frame. Right, middle, and multiple clicks use coordinates directly.
- `drag` always attempts to release the button, even on failure or cancellation after `mouseDown`. `mouseUp` runs outside cooperative cancellation so the button cannot stay held.
- Targeted `typeText` focuses via accessibility and falls back to a coordinate click if focus fails. If the element disappeared, it fails: whatever occupies the old position was not approved.
- `setValue` retains the previous value for undo.
- `wait` cooperates with cancellation in 25 ms slices.
- The executor does not consult the `SafetyGate`: composition is the caller's responsibility.

## What interrupts an action

Real mouse and keyboard input interrupt only while Lumiere is acting. Moving the mouse while it is listening, thinking, or awaiting confirmation does not cancel anything. Double Esc and voice still interrupt; in a continuous loop, the first Esc stops it.

## Synthetic input (`CGEventInputDriver`)

- Events use a private `CGEventSource` and carry the marker `0x5645_5253_0000_0001` in `eventSourceUserData`, so the app does not interrupt itself.
- Text is typed in chunks of up to 20 UTF-16 units without splitting surrogate pairs.
- The `CGEventTap` is `.listenOnly`. It starts with the first subscriber, stops with the last, and is reenabled if the system disables it.
- The key map uses ANSI virtual codes. On non-ANSI keyboards (e.g. ABNT2), punctuation can differ; Unicode typing avoids this.
- Without Accessibility permission, execution fails with `permissionDenied`.

## Journal and undo (`Sources/LumiereCore/Journal/`)

- The journal keeps neither the raw step nor typed text: just the identifier, source, risk, and one sanitized line (e.g. `type (23 chars) @e7`).
- The old value for `setValue` stays in memory only, wrapped in `Secret`, with a limit of 4096 bytes per entry. Above that limit there is no undo.
- Undo: `setValue` restores the old value; `typeText` uses Command+Z, which requires the target app to accept the shortcut in the same field.
- The journal limits both entry count and bytes, evicting the oldest entries.
- If cancellation arrives after the effect has been applied, the entry records this and preserves undo.

## App activation

Before activating a process by PID, check the bundle ID (or name): a recycled PID must not activate another app.
