# Choosing a model in Lumière for Windows

The key field is blank when you return to settings. If the interface says a key is saved, leave it blank to keep that key. Never enter a key at an address other than that of the provider that issued it.

### OpenCode Go or API balance?

To use an **OpenCode Go** subscription, choose that plan, not “OpenCode” with API balance or “OpenRouter”. In settings, **“Modelos Go”** (Go models) only queries the model catalog with the entered or saved key. Listing or selecting a model does not verify the subscription, remaining quota or billing eligibility. **“Testar ligação”** (Test connection) checks subscription usage and the selected model in the Go catalog with the same key. These two read-only requests do not send a message, open the microphone or use API balance for testing. A successful test is a snapshot: it does not run the selected model, verify the console's billing setting, guarantee future quota or rule out charges on subsequent requests.

A model listed on a public page is not necessarily available to your key or compatible with this client. If the selection is rejected, keep the key and choose another permitted identifier. Kimi K3 (kimi-k3) returned a written response in Rui's configuration; this is not a guarantee for other accounts or for speech or vision. A catalog lookup does not prove that the model responded.

The provider describes Go as a plan for coding agents; it does not guarantee that it will accept all requests from a desktop assistant. Lumière identifies itself by its own name. To avoid charges beyond your plan limits, check that **Use balance** is off in the OpenCode console. The application does not change that account setting.

- [OpenCode Go plans, models, usage and limits](https://opencode.ai/docs/console/go/)
- [Public Go catalog](https://opencode.ai/inference/go/v1/models)

### Ollama and LM Studio

The application does not bundle local models. Select a server already installed on the same Windows machine and enter the identifier it advertises. For Ollama, an untagged name also matches its literal “:latest” entry; for LM Studio, use the exact identifier. The test reads the catalog: it does not load or download a model or invoke generation. HTTP 200 from the server alone is no longer enough to confirm the model.

Image support is a separate option. A catalog entry does not prove that the model accepts images. If the process environment specifies a proxy, the request to the local server is refused without displaying the proxy address. A loopback connection restricts the application's destination, but does not guarantee that the server itself never forwards data elsewhere.

### Azure AI Speech (neural TTS and STT dictation — free F0 plan)

For a neural voice that sounds less generic than classic local SAPI/WinRT synthesis **and/or** speech recognition without local model storage, Lumière integrates the optional (**opt-in**) **Azure AI Speech** provider. It supports Microsoft's ongoing **Free F0** tier and uses the **same key and region** for both services:

- **Free monthly allowance (Free F0):** **500,000 characters/month** of neural speech (TTS) and **5 hours/month** of speech recognition (STT).
- **Explicit catalog (16 neural voices):**
  - **European Portuguese (`pt-PT`):** `pt-PT-RaquelNeural` (default), `pt-PT-DuarteNeural`, `pt-PT-FernandaNeural`
  - **British English (`en-GB`):** `en-GB-SoniaNeural`, `en-GB-RyanNeural`
  - **US English (`en-US`):** `en-US-AvaMultilingualNeural`, `en-US-AndrewMultilingualNeural`, `en-US-AriaNeural`, `en-US-GuyNeural`
  - **Spanish (Spain, `es-ES`):** `es-ES-ElviraNeural`, `es-ES-AlvaroNeural`, `es-ES-AbrilNeural`
  - **French (France, `fr-FR`):** `fr-FR-DeniseNeural`, `fr-FR-HenriNeural`, `fr-FR-VivienneMultilingualNeural`, `fr-FR-RemyMultilingualNeural`
- **Setup and region selection:**
  - In **“Definições → Voz”**, enable **“Voz Azure Neural”** (TTS) and/or **“Ouvir com Azure (STT)”**, using the same F0 region and key (stored only in the **Windows Credential Manager**).
  - If `westeurope` returns `locationineligible` when you create the resource in the Azure portal, choose **`francecentral`** (or another eligible European region).
- **Security and fidelity:**
  - Requires explicit opt-in, a syntactically validated Azure region identifier (SSRF protection; this is not an official-region allowlist) and the user's own subscription key (`Ocp-Apim-Subscription-Key`, never exposed in logs or errors or stored in Git).
  - Automatically disabled in **local mode (`.localOnly`)**, which overrides every remote voice setting.
- **Precedence:** outside local-only mode, enabling **“Voz Azure Neural”** selects Azure for speech synthesis instead of the local Windows WinRT/SAPI voice, even if a local voice was previously selected; enabling **“Ouvir com Azure (STT)”** likewise takes precedence over the configured provider's dictation. If Azure fails, Lumière does not silently switch to the local voice or another provider; the written response remains available. When Azure TTS is not enabled, Automatic mode uses an eligible local WinRT `pt-PT` voice first, with classic SAPI `pt-PT` as the local fallback.
  - For Portuguese, only `pt-PT` is accepted; `pt-BR` requests or mismatched voice/language pairs are refused without silent fallback.
  - All text is XML/SSML-escaped before transmission. Audio streams directly as mono 24 kHz PCM and the written answer remains available on failure or if the quota is reached (HTTP 429).

### Local Whisper dictation: not available in the normal build

Local/offline speech-to-text is **not available** in the normal build, including in `.localOnly` mode. The Whisper folder and model-profile controls are hidden or disabled because they are not consumed by this build: any previously stored folder/profile preference is preserved but has no effect. Lumière does not scan a user-selected folder, load an external engine or DLL, or download model weights. Downloading `whisper.cpp` or GGML weights such as `ggml-base.bin`, `ggml-small-q5_1.bin`, or `ggml-large-v3-turbo-q5_0.bin` does not enable dictation, and no profile, folder, or CPU/GPU choice changes that.

Local dictation requires a future, explicitly approved x64 distribution containing the reviewed engine, approval manifest, and a compatible bundled model, verified before the microphone opens. Until then, typing remains available in local-only mode and Lumière must not fall back to a remote transcription service. See the [speech and dictation guide](voz-e-ditado.md) and the [Whisper approval criteria](voz-whisper-aprovacao.md).

This is a code revision, not a practical test of the interface, speech, vision or a fresh installation.
