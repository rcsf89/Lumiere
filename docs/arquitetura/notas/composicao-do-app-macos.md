# macOS app composition

The executable lives in the menu bar. `Sources/LumiereApp/AppComposition.swift` instantiates adapters, providers, windows, the shortcut, and the HUD. `Sources/LumiereMac/AppShell/SessionAssembly.swift` assembles each session from production or test ports.

## Decisions

- **One session, one gate.** Each `makeSession` creates a `SafetyStepGate` with its own third-party text tracker. The journal belongs to the composition and spans sessions.
- **No input monitor, no turn.** If the real monitor fails to start, the turn is refused: interruption would be impossible without it.
- **Additional facts can only tighten the gate.** `SessionGateEnrichment` reads the clipboard only on a paste gesture (⌘V, `AXPaste`, or the Colar/Paste menu item). It classifies the contents in memory (`ClipboardClassifier` and shell markers) and never retains them. Anything the composition does not know stays `nil`.
- **Filter outbound data.** The snapshot sent to providers excludes the app's own UI and strips `value`, `placeholder`, and `help` from secure or hidden fields, even with an injected observer. This does not mask other apps' pixels.
- **No automatic cloud fallback.** Cloud transcription is a separate choice and requires a voice provider with a key.
- **Onboarding demo** (opening Calculator) counts as complete only after a successful action appears in the journal. A planner that just returns `done` has done nothing. The demo can be skipped.
- **Shortcut** (default ⌥Space) uses `RegisterEventHotKey` without Input Monitoring. The new shortcut is registered before the old one is released. For modifier-only shortcuts, see [`atalho-so-com-modificadoras.md`](atalho-so-com-modificadoras.md).
- **Keys** go to the Keychain. Closing the window discards the secure field. “Testar conexão” makes a paid call only from the button that discloses its cost.
- **Listing models** uses `.popover(item:)`: separate states for data and presentation caused the popover to measure only its margins (32 pt). It reuses the saved key only if the address has not changed.

## Permissions

An interruptible loop needs Accessibility, Screen Recording, and Input Monitoring. Voice requires Microphone and, with Apple Speech, Speech Recognition. See [`onboarding.md`](../onboarding.md) for pane names by macOS version. The app never approves a request itself.

## Launch animation and packaging

`scripts/package-app.sh` compiles `AppShell/Shaders/Mare.metal` and includes `Mare.metallib` before signing. If the tools are missing (`xcodebuild -downloadComponent MetalToolchain`), it warns and continues: the app uses native material without the extra refraction. Reduce Motion replaces the animation with an opacity transition. `LUMIERE_REPLAY_ONBOARDING=1` replays the opening without losing progress.
