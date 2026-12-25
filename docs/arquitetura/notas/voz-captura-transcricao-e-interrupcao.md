# Voice: capture, transcription, and interruption

`VoicePipeline` (`Sources/LumiereRuntime/Voice/`) is a portable actor connecting the microphone, STT session, and assistant speech exclusively through protocols.

## End of turn

A turn ends after speech followed by silence (default 700 ms). Below ~600 ms natural pauses cut off sentences; above 800 ms conversation feels slow. Every millisecond adds directly to perceived latency. The provider's final transcript alone does not end a turn while sound continues. Less than 150 ms of speech (a click, door, or keystroke) does not open a turn.

The guaranteed order is partials, final, then `.endpointReached`. `finishInput()` returns only after emitting the final result. For providers that do not honor this, the pipeline waits up to 500 ms. Chunks must have increasing `hostTimeNanos`.

## Voice interruption (barge-in)

The microphone stays open while the assistant speaks, and audio continues to STT. Nothing interrupts in the first 300 ms; sound during that period provides the echo reference. Afterward, only sound above both the speech threshold and a margin over that reference counts. See `BargeInGate`.

## Lowering music while the user speaks

`ListeningVolume` (`Sources/LumiereMac/Audio/`) contains the rules; `SystemSoundOutput` only talks to Core Audio.

- **When it lowers:** with the option in effect (see below), when the shortcut is held past the tap threshold (300 ms, `ShortcutHold.tapLimit`), or when the user has called the assistant by name and is about to give a request. Another app must be producing sound. “Ativar escuta” and the window left open after a request do not lower volume.
- **By how much:** the default output goes to 20% of its previous level in 80 ms and returns in 250 ms.
- **When it returns:** on shortcut release, completion, cancellation, or failure.
- **What stays unchanged:** headphones, outputs without independent volume, and muted outputs. A Bluetooth output counts as headphones unless it identifies itself as a speaker.
- **User volume changes:** if the user changes it meanwhile, the new value wins. A volume key pressed by the app (“abaixa o volume”) waits until the previous volume returns (`beforeVolumeKey` in `CGEventInputDriver`).
- **App crash:** before any change, `Lumiere.loweredVolume` records the device, old volume, and set volume. On next launch the app restores the volume if it still matches the value the app set. A disconnected output is restored after reconnection.

The setting is under Settings › Voice (`Lumiere.lowersSoundWhileListening`). The user's choice always wins. Without an explicit choice, volume is not lowered if the app can capture Mac audio to remove music from the microphone (Screen Recording allowed, or the audio tap previously requested and not denied; the same `mayCapture` as `SystemAudioReference.Driver.live`); otherwise it is lowered. This is checked at the start of each listening session: only permissions are read, no capture is opened. The switch reflects what will happen and updates with permissions.

## Failures and lifecycle

- `start`, `stop`, and `cancel` are idempotent. A `start` immediately after a `stop` is not lost.
- `stop()` does not hang on a task that ignores cancellation (500 ms ceiling).
- An audio or transcription error stops listening and is published just once on `errors`; no empty transcript is fabricated.

## Apple framework pitfalls

- `AnalyzerInput(buffer:)` terminates the process (SIGTRAP) for float32 buffers in the SDK used. Audio is first normalized to PCM16.
- Finalizing `SpeechAnalyzer` returns only after the input stream closes. A finalized analyzer cannot restart: each utterance creates a new one.
- Apple TTS did not deliver the end sentinel buffer. Completion comes from delegate `didFinish`, `stopAll()`, or cancellation.
- Stereo PCM must respect `isInterleaved`; sample reads and writes live in one place (`PCMBufferAccess`).
- Apple Speech (`SpeechAnalyzer`) requires macOS 26.

## OpenAI-compatible STT and TTS

Transcription sends one WAV per utterance to `/v1/audio/transcriptions`. Speech uses `/v1/audio/speech` with 24 kHz PCM16. An odd byte at the end of a network chunk is retained for the next chunk so samples are not split.

## Tests without wall-clock assumptions

Fixed waits (“collect events for 400 ms”) failed under CI load. Tests wait for the expected event with a safety timeout, and establish the absence of events through causal order (a sentinel turn after the noise).
