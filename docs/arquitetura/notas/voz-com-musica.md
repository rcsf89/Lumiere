# Voice with music playing on the Mac itself

When music plays over the speakers, the MacBook microphone picks it up along with the voice, and requests get lost. The Mac knows what is playing, so `EchoCanceller` (`Sources/LumiereMac/Audio/EchoCanceller.swift`) learns the path from speaker to microphone and subtracts the music. This stage includes only that component and the benchmark; it is not yet wired into the app.

## Computation

- 16 kHz, 256-sample blocks (16 ms), no added output delay.
- Frequency-domain filter with 12 parts of 16 ms (192 ms of room response) and two references: channel sum and difference, which are less correlated than left and right.
- Per-frequency Kalman update (Enzner and Vary model, 2006; partitioned form by Kuech, Mabande, and Enzner, 2014). The microphone residual counts as measurement noise: when someone speaks, the filter learns less rather than unlearning. The calculation immediately includes 30% of the current block's error to avoid corrupting the existing estimate at speech onset.
- Delay (0 to 300 ms) is estimated from whitened cross-correlation between microphone and reference over about 0.3 s of music. The filter starts at least 10 ms before the loudest sound.
- In the first second after finding the delay, each block also revisits two previous blocks. Starting from zero on the real recording, this yields an extra 3 to 13 dB between 0.5 and 1.5 s of music.
- `personSpeaking` compares the residual with the expected remaining music and ambient noise in 10 bands from 190 Hz to 5 kHz.
- `outputGainChanged` scales what has been learned. `reset` clears everything for a microphone or speaker change. Between listening sessions, simply retain the object.

## Real recording

MacBook Pro, built-in speakers and microphone, volume 0.56, 74.5 s, 22/12/2026. The recording is not in the repository. Above 300 Hz (below that, microphone rumble is louder than the music):

| Music-only segment | Attenuation |
|---|---|
| 0.5 to 1 s / 1 to 1.5 s / 1.5 to 2 s from the start | 8.6 / 13.4 / 10.8 dB |
| 2 to 3 s / 3 to 5 s | 15.2 / 20.6 dB |
| Right after 13 s of nearly continuous speech | 13.2 dB |
| Following segments | 26 to 29 dB |
| Starting cold at 5 other points, after 0.5 / 1 / 1.5 s | 16 to 21 / 21 to 25 / 24 to 27 dB |

- `personSpeaking`: no false positives in 2181 music-only blocks; detected 677 of 717 loud-voice blocks; all 24 speech onsets detected within 32 ms.
- With a reference from a different time (as with headphones, where the music does not reach the microphone), output changes by 0.01 dB.
- Cost: 23 µs per block on the MacBook Pro used for recording and 33 µs on an M1, 0.1 to 0.2% of one core; nearly double in the first second.

## Recognized text

The app's Parakeet on the same Mac, over the recording's 23 speech segments:

- **Without** the canceller, 10 segments lost or substituted words in the request; one was transcribed in a different alphabet.
- **With** it, the requests in those 10 segments became readable, and none of the other 13 got worse.
- Proper names remain incorrect with or without cancellation: the app name has variable spelling, and YouTube becomes “o tube” in three segments.

There was no independent reference transcript. The comparison uses the two outputs and the request list agreed before the recording. Given these results there is no further residual noise reducer: it could only distort the voice.

## Limits

- One recording, one Mac, one volume, one person.
- Notes not heard before reach frequencies the filter does not yet know, causing momentary drops in attenuation in the first few seconds.
- If the speaker distorts badly at high volume, distortion is not removed: the model is linear.
- The benchmark simulation measured only attenuation in dB and speech detection. Its transcript has not yet been measured.
