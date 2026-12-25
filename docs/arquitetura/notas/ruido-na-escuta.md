# Noise during listening (issue #13)

Measured on 20/12/2026 on a development Mac (macOS 27). The detector (`VoiceEndpointing`) reports speech onset only after 150 ms of above-threshold audio, allowing pauses of up to 100 ms. It evaluates ~20 ms windows within each microphone block. The same minimum arms speech-end detection. No audio is trimmed: the detector only decides which events to emit.

The measurements used a fixed threshold of 0.02 RMS (−34 dBFS). The code subsequently gained an adaptive noise floor (`adaptiveNoiseFloorEnabled`), which the figures below do not cover.

## Method

14 pt-BR requests spoken by the synthetic Luciana voice (`say`), 3 speeds and 2 pitches, at −26 dBFS; fan noise, synthetic music, and background conversation at signal-to-noise ratios of 15, 10, and 5 dB, plus a quiet room (140 files). Recognition used the app's providers: on-device Apple Speech and Parakeet.

## Word error rate (15, 10, and 5 dB combined; ± 95% interval)

| Noise | Apple | Apple + `afftdn` | Parakeet | Parakeet + `afftdn` |
|---|---|---|---|---|
| Silence | 20.0% ±8 | 18.8% ±10 | 7.5% ±7 | 7.5% ±6 |
| Fan | 20.4% ±5 | 20.0% ±5 | 10.4% ±4 | 10.8% ±5 |
| Music | 14.6% ±5 | 24.6% ±7 | 6.7% ±3 | 11.2% ±5 |
| Conversation | 32.5% ±8 | 44.2% ±9 | 25.0% ±13 | 33.3% ±15 |

- Fan noise and music barely interfered; background conversation had the largest effect.
- The conventional `afftdn` noise reducer (reference only; **not** macOS voice processing) did not help and made results worse with variable noise.
- From the end of input to the final transcript: median 40 to 56 ms for both engines with every noise type.
- Apple's first partial appeared at fixed audio positions (around 1.1 s and 2.05 s from stream start), 0.85 s to 1.55 s after speech onset.

## Minimum speech duration

- Without it, 8 of 56 easy files (silence and 15 dB) had a false start. At 150 ms, there were none and no speech was lost across 140 files.
- Short synthetic sounds (key, click, clap, door, glass) do not start a turn; fast typing (240 ms) does.
- The transition spans roughly one window: up to 120 ms never triggers; from 160 ms onward always triggers.
- Evaluating entire blocks failed: the tap delivers 100 to 400 ms at once. With 400 ms, five of six noises started a turn, hence the windows.
- Quiet voices are the limit: isolated words started a turn in 10 of 12 cases at −32 dBFS and 0 of 12 at −38 dBFS.
- With strong noise the fixed threshold failed to end the turn (at −31 dBFS, it never ended).
- Speech-end detection evaluates the whole block: medians of 657, 732, and 1291 ms after speech with 20, 100, and 400 ms blocks.

## “Reduzir ruído” (reduce noise)

`VoiceInputSettings` (`Lumiere.reduceNoise`), read at the start of each listening session, enables system voice processing with minimal attenuation of other sounds. **Off by default.**

We measured other apps receiving the microphone signal about 27 dB quieter while Lumiere is open with this option enabled. This happens even when it is not listening, because the audio engine stays ready for the next shortcut. It is a known macOS defect ([WebKit 294623](https://bugs.webkit.org/show_bug.cgi?id=294623), [Mozilla 1922313](https://bugzilla.mozilla.org/show_bug.cgi?id=1922313)). In actual use with the option off, recognition worked well.

The option lives under Settings › Voice and takes effect immediately: the prepared engine is replaced. When disabled, the voice-processing engine is released immediately or, if in use, when listening (or a reply playing through it) ends.

Existing choices are preserved. The benefit in noisy places has not yet been measured: voice processing does not run on a file (error −10863 in offline mode).

With the option off, nothing cancels the echo of spoken replies. `VoicePipeline` prevents the app from hearing itself: outside hold-the-shortcut mode, audio heard during a reply does not reach the recognizer unless someone speaks substantially louder than the reply (`BargeInGate`).

Read the microphone format **after** enabling voice processing, which reconfigures the nodes.

## Measurement limits

One synthetic voice, 80 words per condition (each error is worth 1.25 points), digitally mixed noise, one run per file. Compare conditions; do not treat the absolute error as representative.
