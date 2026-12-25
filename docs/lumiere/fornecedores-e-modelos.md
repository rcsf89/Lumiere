# Choosing a model in Lumière for Windows

The key field is blank when you return to settings. If the interface says a key is saved, leave it blank to keep that key. Never enter a key at an address other than that of the provider that issued it.

### OpenCode Go or API balance?

To use an **OpenCode Go** subscription, choose that plan, not “OpenCode” with API balance or “OpenRouter”. In settings, the Go check queries subscription usage and the model catalog for the same account. These are two read-only requests with the same key: they do not send a message, open the microphone or use another balance for testing.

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
  - Requires explicit opt-in, a validated official Azure region (SSRF protection) and the user's own subscription key (`Ocp-Apim-Subscription-Key`, never exposed in logs or errors or stored in Git).
  - Automatically disabled in **local mode (`.localOnly`)**.
  - For Portuguese, only `pt-PT` is accepted; `pt-BR` requests or mismatched voice/language pairs are refused without silent fallback.
  - All text is XML/SSML-escaped before transmission. Audio streams directly as mono 24 kHz PCM and the written answer remains available on failure or if the quota is reached (HTTP 429).

### Offline local Whisper (`whisper.cpp`)

For **100% offline** dictation without monthly limits (compatible with `.localOnly`), Lumière can store settings for a local GGML Whisper model under **“Definições → Voz → Whisper Local (Offline)”**:

- **No binaries or weights in Git:** the user downloads just the `whisper.cpp` engine and the desired model profile to a local folder (e.g. `C:\LumiereWhisper`).
- **Three profiles supported in Settings:** `ggml-base.bin` (~155 MB), `ggml-small-q5_1.bin` (~195 MB) and `ggml-large-v3-turbo-q5_0.bin` (~560 MB; described as providing excellent quality in `pt-PT`, `en-GB`, `en-US`, `es-ES` and `fr-FR`, with 0% CPU at idle).

For step-by-step instructions (Azure portal, Whisper model comparison, CPU vs. GPU and OpenAI/Groq `/audio/transcriptions`), see the **[complete speech and dictation guide](voz-e-ditado.md)**.

This is a code revision, not a practical test of the interface, speech, vision or a fresh installation.
