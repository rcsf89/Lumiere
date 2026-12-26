# Windows input choice and local level check

In **Definições → Microfone…**, select a specific capture device, the Windows
communications default, or text only. **Guardar** in the parent settings window
saves the choice. Merely opening, selecting, saving or unlocking does not start
the test. An installation without an explicit input choice stays text-only;
this also applies to upgrades without a stored endpoint. If an exact device is
missing, other devices are never substituted. The local preference stores its
stable WASAPI ID, not its display name. The ID is not in provider test forms.

**Testar microfone** requires a hardware-classified click on the native button
or Enter/Space while the button has focus. Programmatic button invocation
cannot start capture. The native source check uses the same Windows origin
and application input-marker policy as the confirmation review; trusted
UIAccess software may also be classified as hardware (not a proof of identity).
Stop, Esc and closing remain available without that start-only restriction.

The test measures up to five seconds of local mono PCM16 RMS. The
percentage is relative digital amplitude (not a calibrated sound-pressure
measurement). Zero/silence differs from no frames, loss of a device and a busy
capture lane. No sample data is retained, no speech is transcribed, no files
are written and no provider is contacted by the meter. **Parar teste**, leaving
or closing the window, changing devices, locking, a controller session/build
or a settings save/test invalidate the measurement. The native shell's Stop
also revokes the live test and any outstanding press before dispatching its
callback, even when no controller session exists. The gesture is bound to the exact dialog, button, selection and eligibility
epoch; a close (even if native handles are reused), focus/device change,
or any cancellation retires the grant. Native dispatch and admitted Swift
work hold balanced inhibition leases until they return. A stale eligible
publication cannot permit a check while either lease remains. A new
deliberate physical gesture is allowed once eligibility is restored.
No automatic resume. Capture revocation is cooperative: it invalidates
the admission and discards late meter updates, but cannot atomically cancel
a WASAPI driver call already in flight (including Start/Stop). Confirm
cessation and measure the cutoff on an authorised offline test system. For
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
- Fabricated WM_COMMAND/BM_CLICK, marked SendInput, repeated/modifier keys,
  a denied/unfinished press and a revocation between down/up; the test must
  remain stopped. Verify the intended physical mouse and keyboard gestures.
- Native tray/pill Stop without foreground change, Stop/close, focus loss,
  lock, suspend, provider test/save and simultaneous
  invocation before or during a diagnostic; no sound should reach transcription.
- Real 100–200% DPI, keyboard/Narrator navigation and the five-second cutoff.
