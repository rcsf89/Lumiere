# Speech and dictation in Lumière (`Lumiere.exe`)

This guide explains how to set up and use speech in **Lumière** for Windows, both to hear responses read aloud and to dictate requests using a microphone.

---

## 1. How speech works in Lumière

Speech consists of two independent capabilities:

| Capability | What it does | Examples in Lumière |
| --- | --- | --- |
| **Speaking (TTS — *text-to-speech*)** | Lumière reads responses aloud. | Local Windows voices (WinRT/SAPI `pt-PT`) or optional **Azure AI Speech Neural**. |
| **Listening (STT — *speech-to-text* / dictation)** | You speak into the microphone and Lumière transcribes your request. | **Azure AI Speech (STT)**, **offline local Whisper (`whisper.cpp`)**, or an **OpenAI-compatible provider (`/audio/transcriptions`)**. |

### Strict European Portuguese rule (`pt-PT`)

- For Portuguese, Lumière accepts **only `pt-PT`**.
- There is **never a silent fallback to `pt-BR`** or an automatic switch to another language or provider without an explicit user choice.
- Configuring a text provider (for example OpenCode Go or Ollama) does **not** automatically enable speech or send audio without explicit authorization under **“Definições → Voz”** (Settings → Speech).
- If speech synthesis fails or reaches a quota limit, **the written response remains visible** in the Lumière capsule.

---

## 2. Option 1 — Azure AI Speech (Free F0 plan)

> **Recommended for getting started without using local model storage.**

Microsoft Azure AI Speech's ongoing **Free F0** tier includes the following every month at no cost using the **same key and region**:

- **500,000 characters/month** of **neural speech (TTS)**;
- **5 hours/month** of **speech recognition (STT)**.

### Languages and catalog of 16 neural voices

Lumière exposes an explicit catalog of **16 neural voices** across 5 languages:

| Language | Available neural voices |
| --- | --- |
| **European Portuguese (`pt-PT`)** | `pt-PT-RaquelNeural` *(default)*, `pt-PT-DuarteNeural`, `pt-PT-FernandaNeural` |
| **British English (`en-GB`)** | `en-GB-SoniaNeural`, `en-GB-RyanNeural` |
| **US English (`en-US`)** | `en-US-AvaMultilingualNeural`, `en-US-AndrewMultilingualNeural`, `en-US-AriaNeural`, `en-US-GuyNeural` |
| **Spanish (Spain, `es-ES`)** | `es-ES-ElviraNeural`, `es-ES-AlvaroNeural`, `es-ES-AbrilNeural` |
| **French (France, `fr-FR`)** | `fr-FR-DeniseNeural`, `fr-FR-HenriNeural`, `fr-FR-VivienneMultilingualNeural`, `fr-FR-RemyMultilingualNeural` |

Lumière refuses `pt-BR` requests and mismatched voice/language combinations without silent fallback.

### Create the resource in the Azure portal

1. Open the official Speech service creation page in the Azure portal:
   [https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices](https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices)
2. Sign in with your Microsoft/Azure account and select your **subscription** and a **resource group** (you can create one, e.g. `rg-lumiere-voz`).
3. Under **Region**, choose a nearby European region.
   - **Practical note:** if `westeurope` returns `locationineligible` (temporary F0 unavailability in that region), choose **`francecentral`** or another eligible European region such as `northeurope` or `swedencentral`.
4. Under **Pricing tier**, select **Free F0** (1 free resource per subscription).
5. Select **Review + create**, then **Create**.
6. When the resource is ready, open it and go to **Resource Management → Keys and Endpoint**. Copy:
   - **KEY 1** (or KEY 2);
   - **Location/Region** (the lowercase technical identifier, e.g. `francecentral`).

### Configure Lumière

1. Open **Lumière** (`Lumiere.exe`) and go to **“Definições → Voz”**.
2. **For Lumière to speak (TTS):**
   - Enable **“Voz Azure Neural”**.
   - Enter the **region** exactly as shown in the Azure portal (e.g. `francecentral`).
   - Paste the **F0 key** in the key field. It is stored **only in Windows Credential Manager**. The field is blank when you reopen settings; leave it blank if a saved key is indicated.
   - Choose the desired **neural voice** (e.g. `pt-PT-RaquelNeural` or `pt-PT-DuarteNeural`).
3. **To speak to Lumière (STT):**
   - In the same section, enable **“Ouvir com Azure (STT)”**.
   - Lumière automatically reuses the **same key and region** configured above. You do not need a second resource.
4. Save the settings.

### Privacy and security (Azure AI Speech)

- **Local mode (`.localOnly`):** when local mode is active, both Azure TTS and STT are **automatically disabled**; no audio or text is sent to the cloud.
- **Protected secrets:** the key is never written to plaintext configuration files or exposed in logs or error messages, and **must never be stored in Git**.
- **Destination and SSML validation:** the region is checked against official Azure regions (SSRF protection) and all TTS text is XML/SSML-escaped before transmission.

---

## 3. Local Whisper dictation: what works in this version

Selecting a folder or profile in Settings stores only a preference. Lumière does not scan that folder, load external DLLs or download models. Installing whisper.cpp separately is unnecessary and does not enable dictation.

Local dictation requires an x64 distribution containing the engine, approval manifest and a compatible bundled model. The application checks the model before opening the microphone; if unavailable, typing remains possible. It never switches to a remote service. Selecting a model does not guarantee European Portuguese quality. See the [approval criteria](voz-whisper-aprovacao.md).

---

## 4. Option 3 — OpenAI-compatible provider (`/audio/transcriptions`)

If you already use an API key from a provider supporting the standard `/audio/transcriptions` endpoint, you can use it for dictation:

- **OpenAI:** models such as `whisper-1` or `gpt-4o-mini-transcribe`;
- **Groq:** models such as `whisper-large-v3-turbo`.

### Enable it

1. Open Lumière **“Definições”** (Settings) and check that your provider and its key (stored in Windows Credential Manager) are configured.
2. Under **“Definições → Voz”**, explicitly enable **“Reconhecimento de voz”** (speech recognition) and specify a transcription model supported by your provider.
3. Save the settings.

Like Azure AI Speech, this option requires explicit opt-in and is **automatically disabled in local mode (`.localOnly`)**.

---

## 5. Which option should I choose?

| Need | Recommended option |
| --- | --- |
| Natural neural speech in `pt-PT` **and** dictation without model storage or payment | **Azure AI Speech (Free F0)** — 500,000 characters/month TTS + 5 hours/month STT. |
| Dictation without Internet access | Requires a version with the approved engine and model bundled. Otherwise use the text box. |
| An existing OpenAI or Groq account using the same API for dictation | **OpenAI-compatible provider (`/audio/transcriptions`)**. |

### Related documentation

- [Providers and models](fornecedores-e-modelos.md)
- [Local SAPI `pt-PT` speech](voz-sapi-pt-pt.md)
- [Offline `pt-PT` speech](voz-offline-pt-pt.md)
- [Whisper candidate approval](voz-whisper-aprovacao.md)

---

*Documentation by **Antigravity (Google Gemini)**.*
