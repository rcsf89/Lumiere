# TapBench

Measures the Core Audio tap (`SystemAudioTap`), which gives the app access to Mac playback with audio-only permission. For developers only.

`Sources/TapBench/FromTheApp` links to app files, so the benchmark measures production code.

```sh
bench/TapBench/run.sh 20
```

**On the first run, macOS asks for permission.** Be at the Mac and click “Permitir” (Allow). Rebuilding with changes alters the signature and macOS may ask again. `run.sh` assembles a small app because running directly in the terminal would assign the permission to the terminal.

Leave music playing in another app. Partway through, change the volume and audio output (speaker, headphones) to see what happens. Nothing is recorded: only numbers are shown on screen and in `~/.lumiere-build/tap-bench/last-run.txt`.

| Line | Meaning |
|---|---|
| `Open after` | Time to start; the first run may include time waiting for the click |
| `first block`, `first sound` | When the first block and first nonzero sound arrived |
| `blocks`, `sizes` | Number of blocks and frames per block |
| Per-second `level` | Signal level; compare with `gain` when changing volume: the filter expects a level that does **not** change with it |
| `holes`, `overlaps` | Blocks whose start differs from the previous block's end by more than 1 ms |
| `time jumps` | Number of clock jumps exceeding 20 ms, the app's limit |
| `delay` | Time from the block's first frame until delivery to the app; the microphone waits up to 120 ms |

`only zeros` while music is playing means permission was denied.
