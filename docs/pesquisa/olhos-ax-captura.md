# Lumiere's eyes: permissions, AX and capture (19/12/2026)

The spike (`spikes/EyesSpike/`) ran on an 8 GB M1 Mac mini, macOS 27.2.1, Swift 6.4.2, from a remote terminal over SSH. It is read-only: it does not click, type, change TCC or save screenshots.

Conventions: **[FACT]** = observed in the spike; **[EXTERNAL]** = documented outside the project; **[INFERENCE]** = conclusion or recommendation.

## 1. Findings

- **[FACT]** In the remote context (`launchctl managername` = `Background`), `AXIsProcessTrusted()` and `CGPreflightScreenCaptureAccess()` return `false`, and `SCShareableContent.current` fails with `SCStreamErrorDomain` -3801.
- **[FACT]** Consequently this study has **no real measurements** of the AX tree, hit-testing, `SCScreenshotManager`, `SCStream`, CPU or memory; only the synthetic baseline in section 3.

## 2. Which process TCC treats as responsible in an SSH session

- **[FACT]** The responsible process is not the binary requesting permission but the session wrapper: `/usr/libexec/sshd-keygen-wrapper`. The `tccd` log shows the spike as `accessing` and the wrapper as `responsible`/`subject`, even after `nohup` has detached the parent process from `sshd`.
- **[FACT]** macOS does not prompt for this binary: `Platform binary prompting is 'Deny'`; for screen capture, `does not allow prompting; returning denied`.
- **[EXTERNAL]** The same behavior is described in [`zzjcool/krd#219`](https://github.com/zzjcool/krd/issues/219), [krd's `DEPLOY.md`](https://github.com/zzjcool/krd/blob/main/docs/DEPLOY.md) and [“Taking Mac App Screenshots In A VM”](https://deallocatedobjects.com/posts/taking-mac-app-screenshots-in-a-vm).

To reproduce the log evidence:

```bash
log show --last 20m --info --debug \
  --predicate 'subsystem == "com.apple.TCC"' \
  | grep -E 'eyes-spike|sshd-keygen-wrapper|AUTHREQ_(ATTRIBUTION|SUBJECT|RESULT)'
```

### Permission options

| Option | Advantage | Disadvantage |
|---|---|---|
| Grant access to `sshd-keygen-wrapper` | Unblocks the remote terminal without a code change | Very broad: **any command** run over SSH by that user can read AX and see the screen |
| Run in a graphical terminal and grant access to that app | Consent follows the app | Every child CLI inherits it |
| **Signed `.app` in the Aqua session** | Narrow grant; identity stays stable across rebuilds | Requires packaging and signing |

**Recommendation:** use the signed app for the product and [`LumiereTestHost`](../arquitetura/testhost.md) for tests. Editing `TCC.db`, using `tccutil reset` or changing SIP is prohibited.

## 3. Synthetic in-memory baseline (not a screenshot)

A deterministic 2880×1800 image was generated in memory (gradient, grid, rectangles and high-frequency detail), with JPEG quality 0.8. There were 15 iterations for JPEG and 30 for the diff.

| Pipeline | Output | p50 resize | p95 resize | p50 encode | p95 encode | p50 resize+encode | p95 resize+encode | Bytes (median) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `maxDimension=1280` | 1280×800 | 0.451 ms | 0.546 ms | 3.505 ms | 4.666 ms | **4.099 ms** | **4.778 ms** | 241,549 B |
| `maxDimension=1568` | 1568×980 | 0.643 ms | 0.686 ms | 5.123 ms | 5.260 ms | **6.048 ms** | **6.133 ms** | 372,446 B |

| Downsampled diff | Input | Reduction | p50 per frame | p95 per frame | No change | With change |
|---|---:|---:|---:|---:|---:|---:|
| `CGImage` → downsampled grayscale + comparison | 2880×1800 | 96×60, threshold 12/255 | **0.773 ms** | 0.817 ms | 0.000 | 0.010416 |
| BGRA `CVPixelBuffer` → direct sampling + comparison | 1280×800 | 96×60, threshold 12/255 | **1.417 ms** | 1.442 ms | 0.000 | 0.010416 |

- **[FACT]** The test change was a central marker covering 10%×10% of the image. It changes about 1% of the samples in the downsampled grid.
- **[FACT]** Raising the maximum dimension from 1280 to 1568 took ~47.5% more time and produced ~54.2% more bytes.
- **[INFERENCE]** JPEG at 1280 plus the diff costs ~5.52 ms per frame: ~1.1% of one core at 2 fps and ~6.6% at 12 fps, excluding the actual costs of `SCStream`, compositing and redaction.
- **[INFERENCE]** The synthetic JPEG byte count does not predict the network or token cost of an actual screen.

## 4. Product implications

1. `PermissionsProvider` must identify the responsible process and open the correct settings pane.
2. Start with `maxDimension=1280` and JPEG q0.8; use 1568 only if decision quality measurably improves.
3. Keep change detection in the producer: do not spend CPU on a static frame or send a duplicate frame to the model.
4. Prune the AX tree to at most 50 interactive elements ([`latencia-jev.md`](latencia-jev.md) §2).
5. Calibrate `changeThreshold` on real screens: small, sharp changes produce low change ratios on the downsampled grid.
6. Record `SCFrameStatus` for each frame.

## 5. Reproduction

```bash
swift run --package-path spikes/EyesSpike eyes-spike probe      # só permissões e contexto
swift run --package-path spikes/EyesSpike eyes-spike ax         # AX, se permitido
swift run --package-path spikes/EyesSpike eyes-spike capture    # captura real, se permitida
swift run --package-path spikes/EyesSpike eyes-spike synthetic  # baseline sintético, sem TCC
swift run --package-path spikes/EyesSpike eyes-spike all --jpeg-quality 0.8 --stream-duration 4
```

`--no-write` prevents writing the result JSON.
