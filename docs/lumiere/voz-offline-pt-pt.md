# Local European Portuguese speech on Windows

**Status: the architecture and adapter are implemented and have undergone source review. No production recognizer is included, no models are installed, and neither accent quality nor runtime behavior has been tested.** As delivered, this copy allows typing in local mode but does not transcribe microphone input. Reading responses aloud in a Portuguese voice is distinct from recognizing speech.

## What is connected

- Windows startup reads the same configuration to select models and speech providers. In local mode it selects **only** the PT-PT recognition adapter and local WinRT/SAPI `pt-PT` synthesis (Automatic: WinRT first, classic SAPI as the local fallback). Because no production recognizer is included, dictation is unavailable in the normal build and typing remains the input method; local text-to-speech does not imply local speech recognition. It never tries a remote provider if a voice or recognizer is missing. In explicitly configured provider mode, the previous selection is retained; this does not promise offline operation.
- Only trusted startup code can supply an `OfflinePortugalDecoder` object. The settings file accepts no DLL, command, executable path, HTTP service or identifier that downloads a model. No object is provided by default. The API does not perform automatic installation or make network requests.
- `VoicePipeline.start` prepares recognition before asking the device to capture audio. Without an injected engine, successful preparation and the exact format, it fails before opening the microphone. This is neither a wake word nor continuous listening.
- The adapter accepts only PT-PT and mono 16 kHz PCM16, up to 30 seconds per utterance (960,000 bytes). It keeps the data in memory and rejects the entire utterance if the size limit or format check fails. It produces a final transcript, not partial results. Cancellation discards late results; physical erasure of RAM is not guaranteed. A future engine must cooperate to stop computation as well.
- SAPI synthesis uses the language attributes of already installed voices. For `pt-PT` it requires identifier 0816 and rejects 0416 (Brazil). If a Portuguese voice is unavailable, the provider returns an error; paths that still discard synthesis errors may be silent. Selection by name and voice previews have not yet been validated.

## Implementation choice

The existing OpenAI-compatible transcription path sends WAV data to a server and is not used to guarantee local operation. Parakeet on Mac uses Core ML; its presence in the source does not install or validate a Windows engine. SAPI synthesis does not prove that offline European Portuguese dictation exists either.

The preferred candidate for the next phase is an **in-process**, multilingual engine with a model obtained in advance and a pinned version (for example, a whisper.cpp integration to be evaluated). No code, binary or model from that project was included. Native Windows dictation would be an alternative only if it supports free-form dictation in the required language variety with the network blocked. Do not select an arbitrary third-party COM recognizer installed on the computer. A local HTTP service does not by itself prove offline processing either.

## Criteria for connecting a real engine

1. Review the origin, version, license, integrity and permissions of the engine and weights. Confirm the policy excludes downloads, subprocesses, telemetry and network access. Do not evaluate with private files.
2. Implement `prepare()` to verify local resources without downloading them; implement `transcribe(pcm16:)` in-process. The API receives audio without filenames or credentials. Bound time and memory and support cancellation. This contract does not sandbox native components.
3. **Only after authorization to execute:** on isolated Windows, block outbound networking and use synthetic PCM followed by authorized PT-PT recordings. Check transcription, time from end of speech to text, accuracy for “separador”/“ficheiro”/“ecrã”, silence, the 30-second limit, cancellation and absence of connections. A test file proves only that configuration; real microphone input and noise still require testing.
4. Do not advertise a working recognizer before obtaining those results. Never switch to pt-BR or the cloud on failure.
