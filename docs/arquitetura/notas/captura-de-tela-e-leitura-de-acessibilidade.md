# Screen capture and accessibility reading

## Capture (`ScreenCaptureKitSource`)

- Geometry uses global points with the origin at top left, as do AX and `CGEvent`.
- `maxDimension` is an output-pixel budget; capture never upscales beyond native resolution.
- Lumiere itself is excluded from the image.
- `idleFPS = 0` becomes 0.2 fps because ScreenCaptureKit has no true zero-fps mode.
- The session must retain `SCStreamOutput`: `SCStream` does not retain it, and otherwise no frames arrive.
- A failure to start the stream reaches the consumer as an error, not a clean end.

## Accessibility (`AXAccessibilityReader`)

- A snapshot covers one root window (focused, main, or first). An app without windows returns an empty snapshot.
- IDs (`@e1`, `@e2`…) are assigned before pruning and last only until the next snapshot. Snapshots are serialized.
- The end-to-end budget is 150 ms, starting before app resolution and lock acquisition. Each AX call gets the lesser of 80 ms and the time remaining. Traversal stops at 2,000 nodes; `truncated` signals a cutoff.
- Requests for interactive elements only skip action reads for passive roles (static text, images, scroll bars, etc.).
- `focus` works only when `AXFocused` is settable.
- Change observers are best-effort: take another snapshot after a relevant change.

## Measurements (19/12/2026)

| Scenario | p50 | p95 | Nodes / elements |
|---|---:|---:|---|
| Complex window, Apple Silicon M1 Mac with 8 GB, macOS 27.2.1 (truncated) | 147.2 ms | 152.2 ms | 244 / 48 |
| Small window, development Mac, macOS 27.3 | 3.9 ms | 16.7 ms | 6 / 3 |

Pure pruning of an email fixture, 1,000 iterations on the 8 GB M1: p50 0.06 ms (CPU only, no accessibility IPC).

## ScreenCaptureKit limitation on macOS 27.3

A process's first capture or stream permanently retains the first `NSWindow` visible at that instant. There is no fix within capture itself. The mitigation belongs to the app lifecycle: the first visible window should be inexpensive and reusable (the overlay panel). This behavior was not observed on macOS 27.2.1.
