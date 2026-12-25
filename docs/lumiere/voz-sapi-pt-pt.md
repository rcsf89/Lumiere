# Spoken responses in European Portuguese on Windows

Microphone recognition and reading responses aloud are different functions. Local read-aloud requires no microphone, API key or locally installed AI model. The model produces text; Windows synthesizes the sound. If no voice is available the written response is still valid.

## Speech language preference

A fresh Windows installation defaults to European Portuguese. An explicit stored preference for Portugal (the selector's `portuguesePortugal` value or locale `pt-PT`, including case and underscore variants) is read as Portugal regardless of the Windows region. The existing `portuguese` selector value denotes an explicit Brazilian Portuguese preference and remains distinguishable from Portugal; it is not silently rewritten. The automatic language option is still a separate choice. This compatibility rule changes only how the saved language is read; the local Portugal voice catalog and its refusal to use another region or remote service remain unchanged.

## Where the voice comes from

- **Modern Windows catalog:** Lumière queries `Windows.Media.SpeechSynthesis.SpeechSynthesizer.AllVoices` and accepts only `pt-PT`. Microsoft documents that this synthesizer uses system-installed voices signed by Microsoft. Selection uses an exact identifier with the internal prefix `winrt:`, then rechecks the identifier and language after selecting the voice. Synthesis receives plain text, not SSML.
- **Classic SAPI:** saved selections remain valid. Lumière requires an installed Microsoft system voice token whose only language is `0816` (Portugal). It checks the identity again after selecting the token. These registry attributes alone do not prove the engine's signature. No OneCore registry keys are copied or modified.
- **“Automática (Portugal)” (automatic):** considers only local pt-PT voices and uses a stable identifier order for eligible modern voices. If the modern engine cannot synthesize, classic SAPI can be used, still restricted to pt-PT. It never falls back to the Windows default voice, Brazilian Portuguese, English or a remote service.
- **User-selected voice:** if the voice disappears or fails, it is not replaced. The value of `Lumiere.sapiPortugalVoiceID` is retained. The user can choose another voice or keep reading. A previously selected remote voice configuration is independent; local-only mode never uses it.

Enumeration neither plays audio nor reads user data. The two catalogs are independent: failure to read one does not remove voices confirmed in the other. In code, `WindowsSapiPortugalVoices.inventory()` returns the list and indicates whether discovery completed. An empty, incomplete list does **not** prove that no voices are installed. Valid metadata does not prove that synthesis and the speaker work either.

## If the voice does not appear

Windows may only have English voices. In Windows **Speech** settings, under **Manage voices → Add voices**, you can install **Portuguese (Portugal)**. Microsoft lists **Helia** for Portugal; Lumière checks the language and identifier rather than requiring that name. Installation is the user's choice and may require Internet access. Lumière does not install or download packages automatically. After installation, reopen Lumière settings to refresh the list.

In a Windows VM, session audio must also be available for the response to be audible. Disk and microphone sharing are not required.

## Interrupt a response

Stopping, muting or starting another response invalidates previous playback. A single thread owns the output device; only that thread opens, writes to, drains and closes it. An interruption discards queued audio instead of waiting for it to play. Both SAPI and WinRT audio production observe cancellation. Cancelling an utterance does not try another voice. A driver that stops accepting samples cannot hold a write indefinitely while continuing to return buffer status.

None of this opens the microphone. Recognition of spoken interruptions during explicitly active capture belongs to the input path. The engine's level detector uses time thresholds to reduce noise and false triggers from echo; it is not acoustic echo cancellation. Effectiveness with speakers, headphones or redirected audio must be measured on real Windows. This change added neither always-on listening nor a guarantee of ambient noise suppression.

## Status of this change

This implementation was reviewed in source only. No build, synthesis, installation, audio trial or access to VM credentials took place in this round. Audible PT-PT responses and behavior on a machine without a Portuguese voice were not validated at runtime.

References: [SpeechSynthesizer and system voices](https://learn.microsoft.com/en-us/uwp/api/windows.media.speechsynthesis.speechsynthesizer), [supported voices and how to add a voice](https://support.microsoft.com/pt-pt/accessibility/windows/narrator/appendix-a-supported-languages-and-voices), [SAPI token attributes](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/ee450856(v=vs.85)).
