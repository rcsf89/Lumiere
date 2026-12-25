# Invoking the app with a single shortcut

The shortcut (or “Digitar comando…”) opens a panel in which the user can speak or type. `InvocationSession` (`Sources/LumiereRuntime/Invocation/`) is a pure, synchronous `struct`: it receives events and returns effects. With no actor or `sleep`, simultaneous events do not cause reentrancy.

## States

`idle → ready → voice | text → submitting → closed(motivo)`

- Opens in `ready` with the microphone on. If voice was skipped during onboarding or text-only mode is active, it opens directly in `text` without ever requesting the microphone.
- `voice`: speech has started; the end of the turn submits it.
- **Typing always wins:** a keystroke or text change discards the audio, closes the microphone, and switches to `text`. An initial `textChanged("")` is ignored so mounting the text field does not disable the microphone.
- Enter submits only nonempty text after trimming surrounding whitespace.
- Esc or the shortcut closes the panel from any state and cancels any in-flight submission.
- After 10 s without input it closes (in `ready` and `text`). The deadline is checked against the injected clock so a late timer does not close the session incorrectly.

## App wiring

- `InvocationPanelController` translates voice events, executes effects, and schedules the timeout only while the panel is open.
- In this mode it is the only voice consumer (`start(monitorVoice: false)`), so the final transcript is delivered only once.
- Voice and text use the same `SessionCoordinator` and safety checks.
- The window can become `key`; clicking outside closes it and returns focus to the previous app.

Manual validation with a real microphone and VoiceOver, and focus restoration across multiple apps and displays, is still outstanding.
