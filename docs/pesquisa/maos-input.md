# Hands and input on macOS: permissions, `CGEvent` and the kill switch

**Date:** 19/12/2026 · **Machine:** Apple Silicon Mac, macOS 27.3 (`26C62`), Swift 6.4 · **Code:** `spikes/HandsSpike/` (separate SwiftPM package)

## Summary

The remote session blocked the probe. The spike builds and is ready, but this study has **no measurements for clicks, typing or the kill switch**. What it does show is why they cannot run there.

1. **The session is outside Aqua** (`launchctl managername` = `Background`), even though a user is logged in at the console (`kCGSSessionOnConsoleKey` and `kCGSessionLoginDoneKey` = `true`).
2. **The responsible process has no TCC permissions:** `AXIsProcessTrusted()`, `CGPreflightPostEventAccess()` and `CGPreflightListenEventAccess()` return `false`. In `.listenOnly` mode, `CGEvent.tapCreate` returns `nil` with both `.cgSessionEventTap` and `.cghidEventTap`.

The probe used read-only APIs, without `CGRequest*`, `tccutil` or `TCC.db`.

## Which process gets permission?

- **Remote session:** the non-system root of the process tree (in this test, a Homebrew `node` binary with an ad hoc signature and a versioned path). Granting access to this binary is not recommended: updates change its identity, any Node script would inherit keyboard and mouse control, and the session would still be `Background`.
- **Graphical terminal:** the terminal app that launches `swift run`.
- **Product:** `Lumiere.app` itself, signed with a stable identity. This grants the least privilege.

**Accessibility** covers `AXIsProcessTrusted()` and posting a `CGEvent`. **Input Monitoring** is required for the listening `CGEvent.tapCreate` tap that distinguishes tagged events from user input and detects the kill switch.

## What the spike measures when permission is available

Safety checks: it opens only its own window (`Lumiere HandsSpike`); before every event it checks that the window is frontmost and is the *key window*; it stops after 60 s; it sends no global shortcuts (only `Cmd+A` in its own field); and it converts AppKit coordinates to `CGEvent` coordinates (`cgY = primaryScreen.frame.maxY - appKitY`) and checks that the point is inside the window.

| Experiment | Parameters | Metrics |
|---|---|---|
| Move and click | 5 repetitions | `move→action`, `down→action`, `up→action` |
| Unicode typing | 3 repetitions of `"Olá, Lumiere — ação 123"` | Duration, characters/s, byte-for-byte equality |
| `Cmd+A` | 3 repetitions | Success rate and time to selection |
| Origin tag | Listening tap | Tagged agent events vs. untagged `Esc` events identified as user input |
| Kill switch (`Esc × 2` within 1 s) | 2 negative cases and 1 positive | Rejections, activation and latency |
| Open Calculator (optional) | Until the app is frontmost | `launch→frontmost` |

## How to run it

Use a graphical terminal with **Accessibility** and **Input Monitoring** enabled for it (or use [`LumiereTestHost`](../arquitetura/testhost.md)). Do not touch the mouse or keyboard during the run, to avoid triggering the focus guard.

```bash
swift build --package-path spikes/HandsSpike
swift run --package-path spikes/HandsSpike hands-spike probe        # só sondagem, funciona em sessão remota
swift run --package-path spikes/HandsSpike hands-spike all          # medições completas
swift run --package-path spikes/HandsSpike hands-spike all --skip-calculator
```

The `window` and `calculator` subcommands and the `--json <arquivo>` flag are also available.

## Lessons for `InputDriver`

1. **Executing and listening require different permissions.** `execute(_:)` requires Accessibility; `userActivity` (the kill switch and detection of the user's mouse/keyboard activity) requires Input Monitoring. If only the latter is missing, the driver should identify it (`LumiereError.permissionDenied(.inputMonitoring)`).
2. **A `Background` session can be misleading:** the system may report `onConsole = true`. Try creating the event tap rather than relying solely on preflight checks.
3. **Use a stable identity for TCC:** the product must not depend on a privileged terminal or interpreter.
4. **Tag the driver's own events:** set `eventSourceUserData` to a 64-bit constant (`0x5645_5253_0000_0001` in the spike) in `CGEventSource(stateID: .privateState)` and ignore key repeat in the `Esc × 2` detector.
5. **Re-enable the tap:** macOS can disable it (`.tapDisabledByTimeout` or `.tapDisabledByUserInput`); the callback immediately re-enables it and never blocks.
