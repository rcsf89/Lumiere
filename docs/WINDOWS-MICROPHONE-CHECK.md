# Windows input choice and local level check

In **Definições → Microfone…**, select a specific capture device, the Windows
communications default, or text only. **Guardar** in the parent settings window
saves the choice. Merely opening, selecting, saving or unlocking does not start
the test. An installation without an explicit input choice stays text-only;
this also applies to upgrades without a stored endpoint. If an exact device is
missing, other devices are never substituted. The local preference stores its
stable WASAPI ID, not its display name. The ID is not in provider test forms.

**Testar microfone** measures up to five seconds of local mono PCM16 RMS. The
percentage is relative digital amplitude (not a calibrated sound-pressure
measurement). Zero/silence differs from no frames, loss of a device and a busy
capture lane. No sample data is retained, no speech is transcribed, no files
are written and no provider is contacted by the meter. **Parar teste**, leaving
or closing the window, changing devices, locking, a controller session/build
or a settings save/test invalidate the measurement. No automatic resume. For
initial testing, open settings before invoking any coordinator. **Voltar às
Definições** returns to the unsaved draft.

The worker uses a steady deadline regardless of UI ticks or audio packets. A
nonresponsive third-party audio driver may delay native teardown. Until its
worker releases the lane, a new capture fails rather than sharing the input.

## QA evidence and remaining manual gates

The standalone test (scripts/tests/windows-microphone-check.cpp) uses fabricated
samples, explicit selection/missing-device callbacks, monotonic times and
revocation. It calls no Windows APIs for devices. This is not hardware,
privacy-egress or PT-PT recognition validation. On an authorized disposable
Windows fixture, still check:
- First use and restart; choose an endpoint among two identically named
  devices, change the Windows default, unplug the selected device and re-open.
- Denied privacy permissions, an occupied device, no frames, silence and
  different relative levels; ensure typed messages remain usable.
- Stop/close, focus loss, lock, suspend, provider test/save and simultaneous
  invocation before or during a diagnostic; no sound should reach transcription.
- Real 100–200% DPI, keyboard/Narrator navigation and the five-second cutoff.
