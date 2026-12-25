# EchoBench

Measures `EchoCanceller` (which removes music playing on the Mac from its microphone signal) by what matters: the text Parakeet recognizes **without** and **with** cancellation. It does not open the microphone or play sound.

`Sources/EchoBench/FromTheApp` links to app files, so the benchmark measures production code and builds using only the command-line tools.

## Simulation

```sh
swift build -c release --package-path bench/EchoBench --scratch-path ~/.lumiere-build/echo-bench
~/.lumiere-build/echo-bench/release/echo-bench --text --detail --model <pasta parakeet-ultra-coreml>
```

Seven requests in two `say` voices over generated music (chords, bass, drums, and a Portuguese vocal), with a simulated room for each speaker, slight saturation, and background noise at RMS 0.003.

- `--lead 1.5,6`: seconds of music before the request. `--ratio -5,0,5,10`: voice level relative to music, in dB.
- Without `--text` the model is not used: only the amount removed is measured, in seconds.
- `--data <pasta>`: directory for generated voices, outside the repository.

| Column | Meaning |
|---|---|
| `dB before / during` | Music removed just before and during the request |
| `false voice / found` | Blocks reporting `personSpeaking` with music only and with voice |
| `learned s` | Seconds of music needed to reach 10 dB attenuation |
| `exact sentences` | Requests recognized exactly: without cancellation, with it, and voice alone |
| `word errors` | Incorrect words: without cancellation, with it, and voice alone |

## Real recording

```sh
echo-bench real <pasta com mic.wav e ref.wav> --cut auto --model <pasta>
```

The two files start together. `--start 29` starts the canceller cold at that second; `--music 29-34` reports attenuation in a music-only section (above 300 Hz); `--headphones` uses a reference from a different time, as if music never reached the microphone. Keep recordings out of the repository.
