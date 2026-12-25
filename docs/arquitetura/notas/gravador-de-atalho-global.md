# Global shortcut recorder

Click the button and press a shortcut to apply it immediately. Rules live in `ShortcutRules` (`Sources/LumiereMac/AppShell/ShortcutRecorder.swift`).

- An ordinary key requires Command, Option, or Control; F1 through F20 work alone. Modifier-only shortcuts require at least two modifiers. Fn is valid only with other modifiers and no ordinary key.
- System combinations (e.g. ⌘Space, ⌘Tab, ⌘Q) are rejected; only the exact combination is reserved.
- Esc cancels, as does Delete without a modifier. The previous shortcut remains active.

## How it works

- `NSEvent.addLocalMonitorForEvents` sees only events in this app and requests no permission. The monitor consumes events and ignores key repeats.
- `keyCode` is a layout-independent virtual code. The key table is filtered by the same parser used for registration, so a recordable key is not rejected later.
- The current shortcut is suspended during recording and restored on every exit (accept, cancel, close window, lose focus, `deinit`).
- The new shortcut is registered before the old one is released, so a conflict never leaves the user without a shortcut.
- Stored values are validated structurally (a fixed list of modifiers and keys). A secret-detection heuristic used here previously rejected valid long combinations.
- The button and notices are announced to VoiceOver.
