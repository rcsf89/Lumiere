# Audio capture and encoding

## `EngineAudioInput`: stopping during startup

The “starting” slot records its owning generation. `stop()` releases it immediately; a new `start()` does not wait for the earlier permission request, which can take tens of seconds. The earlier startup never clears its successor's claim. An injectable `PermissionProbe` makes lifecycle tests possible without hardware or TCC.

## Invalid inputs

- `WAVEncoder` checks `blockAlign`, `byteRate`, and RIFF size in `UInt64` before converting; out-of-range values return empty output or `nil` instead of terminating the process (SIGTRAP).
- When converting to PCM16, NaN becomes silence and infinities saturate at the corresponding limit.

## `AVAudioConverter` and `Sendable`

The converter's input block is `Sendable` in SDK 26.5 but not 27.3. Capturing the buffer and a mutable variable compiles on one and fails on the other. `ConverterInputBox` (a locked class that hands out the buffer only once) works on both.

## Tests

- Tests requiring a microphone or local audio file use `.enabled(if:)` with a reason: if the condition is unmet, they are **skipped**, never passed.
- Real microphone tests run through LumiereTestHost (see [`testhost.md`](../testhost.md)).
