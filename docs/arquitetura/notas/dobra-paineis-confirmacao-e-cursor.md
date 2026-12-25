# Dobra: panels, confirmation, errors, and cursor

## Panels

- The pill, highlight, and cursor use borderless, nonactivating panels that pass mouse events through. A fourth panel receives events only on the confirmation controls and scrollable summary. All refuse focus and use the `.screenSaver` level to stay above ordinary windows, including full-screen ones.
- The anchor is the notch opening. With no cutout, it sits in the center below the menu bar.
- With Reduce Motion, the drop and retraction become 160 ms fades and the cursor jumps directly to its destination.

## Mouse confirmation

- Controls have no shortcut, `AXPress` action, or keyboard focus. The mouse button must be pressed and released on the same control.
- Events without a `CGEvent`, with the agent's marker, or from a source other than `hidSystemState` are rejected. This relies on event metadata; it does not authenticate the hardware.
- Controls accept clicks only after 0.85 s so a click already in progress cannot trigger a newly presented action. The deadline runs from the request.
- Only a confirmation request creates the confirmation screen, with a new identifier each time. Cancellation, hiding, replacement, expiry, an empty summary, or a blocked risk returns `false`.
- Details and the summary go through the redactor before width calculation and view creation. Callers remain responsible for omitting sensitive data.

## Errors

An error is announced to VoiceOver and shown for six seconds on up to two lines, in Portuguese and without interpolating provider data. Closing dismisses the notice without triggering Stop. A new active state or confirmation cancels the previous expiry. Normal session cleanup preserves the notice.

## Cursor (`AzougueCursor`)

Uses global accessibility points. Keep one instance and call `show(at:)`, `move(to:milliseconds:)` and, on arrival, `click()` or `typing()`; finish with `hide()`. Methods return immediately and each new animation interrupts the preceding one. Call `show` again after reconfiguring displays. Reduce Motion removes the 200 ms travel animation.

Physical tests across multiple displays and with Reduce Motion enabled remain outstanding.

## Demo

`LumiereApp --demo` runs a simulated cycle (speech, target, and sending email), then exits. It does not open the microphone, move the real mouse, or send anything.
