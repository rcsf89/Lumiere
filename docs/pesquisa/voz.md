# Voice: stack, local models and real-time interaction (19/12/2026)

Conventions: **[FACT]** = cited source (Benson code, official documentation or published measurement); **[INFERENCE]** = my assessment. Prices in USD; dates checked are shown alongside sources.

## 1. Local STT: available options and download sizes

### In Benson (verified in code; details in `benson.md §6`)

- Local was the default: Earlybird-29M (streaming, MIT/Moonshine), Parakeet Ultra ANE (`parakeet-tdt-0.6b-ultra`, ~600 MB class, downloaded only on explicit request) and Apple Speech (SpeechAnalyzer on macOS 26, fallback on 14–15). Cloud provided optional refinement (`gpt-4o-mini-transcribe`, `whisper-large-v3-turbo`), never the only route.

### 2026 overview (primary sources)

| Engine | Runtime | Size | Languages | Speed/quality **[FACT]** |
|---|---|---|---|---|
| **Apple SpeechAnalyzer** (macOS 26+) | System (macOS-managed assets) | 0 in app | macOS locales | ~0.036 RTF measured; 6 min of audio in ~13–16 s on M4 Air; model runs in a system daemon (~19 MiB in app process) (Scribed Care, Qiita) |
| **WhisperKit** (Argmax OSS) | CoreML/ANE | Tiny 77 MB … Large-v3 1.6 GB; **Large-v3 Turbo 626 MB recommended** | 99 | 48 s/58 s for 48 s of audio on M2 Max (ANE/GPU), per Qiita; without a model, `WhisperKit` automatically downloads “the recommended model for the device” (official README) |
| **FluidAudio Parakeet** | CoreML/ANE | v3 ~477–494 MB; **Ultra ~595 MB** (int8); Redux ~220 MB (iOS 18+/macOS 15+); EOU streaming 120M | 25 European languages (+ja in v3); v2 English | ~120× real time on M4 Pro (1 min ≈ 0.5 s); Ultra beats v3 on every benchmark (LibriSpeech test-other WER 3.81 vs. 4.12%); peak RSS ~125–255 MiB (FluidAudio docs/Korean measurements) |
| **Moonshine** (UsefulAI) | onnx/CoreML | Tiny ~29 MB; Base ~107 MB; streaming Tiny 33 MB / Small 105 MB / Medium 202 MB | 10 (basic)/English | RAM 60 MB (Tiny) … 380 MB (Medium streaming) (published variants table) |
| **sherpa-onnx** (multi-format) | ONNX CPU | Moonshine 44–142 MB; SenseVoice ~890 MB; Cohere ~2.9 GB | Varies | CPU-only; useful for low-RAM Macs / Russian (GigaAM) / Chinese (ScribeCare) |
| **Parakeet EOU / Nemotron streaming** (FluidAudio) | CoreML | 120M / 0.6B | Streaming with 160–2240 ms chunks | Built-in end-of-utterance detection; EOU variants 160/320/1280 ms (FluidAudio Models.md) |

- **[FACT]** WhisperKit exposes **`recommendedModels()` → `ModelSupport`** (“Get locally recommended models for current device”, DeepWiki) and downloads the recommended model automatically when none is specified (WhisperKit README). This directly informs Lumiere's ideal setup: detect hardware and download the right model **without asking the user to choose a size**.
- **[FACT]** Parakeet via FluidAudio/Argmax: v2 476 MB, “9x faster than Whisper Large v3 Turbo… slightly higher accuracy” for English; v3 494 MB has the same speeds and supports 25 languages (Argmax docs). On the Neural Engine, Parakeet Unified measured **0.46 W / 14–37 ms** vs. **2.69 W / 46–53 ms** on GPU (`powermetrics`, M5): ~6× lower power, ~1.5–3× faster (Sotto).
- **[FACT]** SpeechAnalyzer has limits: no diarization or language detection (locale must be set first; a Japanese project uses WhisperKit to detect language and FluidAudio for diarization).

### TTS

- **[FACT]** Benson: **Darian Voice** (standalone binaries, pico/nano/clear, 24 kHz) **is not tracked in Git**; the UI requires manual placement in `Resources/Darian/` (MIT; `DarianTTSPlayer.swift:1-33`). The system fallback is **AVSpeechSynthesizer** (native, $0, offline on macOS).
- **[INFERENCE]** For Lumiere: use AVSpeechSynthesizer as the immediate baseline ($0, zero downloads), and offer a local neural model (e.g. Kokoro/Piper/KittenTTS via sherpa-onnx/FluidAudio) as an opt-in upgrade. Neither needs a network. **[FACT]** This research found no primary source for fully local TTS in Swift beyond AVSpeechSynthesizer. Treat that as a research gap, not a fact about available options.

## 2. Cloud STT APIs: prices and latency

| Provider | Model | Price **[FACT]** | Latency/finding |
|---|---|---|---|
| OpenAI | `gpt-4o-mini-transcribe` | ~$0.006/min (market estimate, Oct 2026, Forasoft) | Typical refinement 150–300 ms (Benson) |
| Groq | `whisper-large-v3-turbo` | ~$0.0000x/min (promotional) | Same as above |
| Deepgram | Nova-3 streaming | **$0.0077/min** ($0.0048 promo); same for Flux EN, with **built-in turn detection** instead of separate VAD | Top cited option for agents in 2026 (Forasoft) |
| Google | `gemini-transcribe-live-1` | Per token (Live API) | 88 languages, 1,000 custom vocabulary terms (Google Live docs) |

- **[FACT]** Deepgram Flux “folds end-of-turn detection into the transcriber, which fixes the interruption problem that wrecks most cascaded pipelines” (Forasoft). If STT already decides when a turn ends, the whole cascade gets simpler.

## 3. Real-time speech-to-speech (STS): when simultaneous listening and speaking helps

Two actual interaction modes in 2026 **[FACTS]** (Google Live docs, comparison tables):

| Family | Modes | Examples | Audio | Session |
|---|---|---|---|---|
| **Turn-based with VAD + barge-in** | Automatic/manual/hybrid VAD; interruption cancels generation and drops pending function calls | Gemini Live 1 (GA); OpenAI Realtime (`server_vad`/`semantic_vad`) | Gemini: PCM 16 kHz in / 24 kHz out; OpenAI: 24 kHz or G.711 | Gemini ~10–15 min (resumption token 2 h); OpenAI up to 60 min |
| **Full duplex** | Listens and speaks simultaneously, backchannels, no customizable VAD | **Gemini Live Duplex 1** (`gemini-live-duplex-1`, v1beta, envelope/1 FPS continuous vision; caps of 1/10/25/50 sessions) · **OpenAI GPT-Live-1** (GA Sep 2026) | Gemini Duplex: continuous 1 FPS video; GPT-Live: PCM 24/16 kHz | GPT-Live: $0.05/min, billed per second, plus separate backend |

- **[FACT] Prices:** OpenAI Realtime `gpt-realtime-2.1` **$32 input / $0.40 cached / $64 output per 1M audio tokens** (mini $10/$20): ~$0.06–0.11/min with cache, up to $0.18–0.46/min without. Gemini Live **$3 input / $12 output per 1M** (~$0.005+$0.018/min); GPT-Live **$0.05/min** + backend. Deepgram Voice Agent (managed cascade): $0.075/min Standard.
- **[FACT] Time to first audio** (Artificial Analysis, 19/11/2026): GPT-Realtime-2.1 High 1.21 s; GPT-Live-1 1.34 s; Gemini 3.8 Live 1.18 s. A vendor test (Stream, Jan 2026; older models + video) measured 0.39 s for OpenAI vs. 3.06 s for Gemini. **The two tests disagree** because transport (WebRTC vs. WebSocket) and video input change the result. There is no single “provider latency” without context.
- **[FACT]** Freefall uses **Gemini Live Duplex** as an optional “Live” mode (`freefall.md §4`): simultaneous listening/speaking and natural barge-in. It runs separately from the plan→act loop rather than replacing it.

### Half vs. full duplex for computer use

- **[INFERENCE]** Turn-based half duplex (speech → transcribe → plan → act → speak result) fits computer use by design: the agent **cannot act while the user is speaking** without discarding the current plan; the voice/mouse kill switch needs silence in the output to be heard. Full duplex (Duplex/GPT-Live) is for continuous conversation and coaching, not desktop actions.
- **[INFERENCE]** In our design, barge-in means `response.cancel` + truncation to the audio already played (OpenAI Realtime's documented `conversation.item.truncate` protocol with exact `audio_end_ms`). Those two events form the minimum contract for a future STS layer.

## 4. AEC, VAD, turn-taking and wake word

- **[FACT] Two-stage VAD** is Benson's pattern. A fast wake-word detector (Earlybird, 80 ms hop) starts the session; Silero VAD (CoreML via FluidAudio, loaded **only from local cache**, no silent downloads) determines activity; **Smart Turn v3.2** (~16 MB, opt-in) uses prosody over 8 s of audio to detect turn completion and **fails open** to silence timers (see `benson.md §6`).
- **[FACT] AEC (echo cancellation):** FluidAudio's LocalVQE v1.3 (real time, 16 ms, CPU-only, opt-in) uses system audio loopback (Core Audio Process Tap, macOS 14.2+) as reference; 0% CPU when disabled or when no headphones are connected. In telephony the absence of AEC makes the LLM hear itself and get stuck in a loop (Forasoft, “pitfall #1”); on the desktop the mic can pick up TTS and start a false turn.
- **[FACT] Lumiere's barge-in design:** instead of waiting for the STS ecosystem, the mic **stays muted** while TTS speaks (half duplex by design). Voice/mouse/keyboard stop is treated as a physical event (`Option+Esc`, `Esc×2`, mouse movement, Benson hardware monitor): desktop barge-in without detecting speech over its own voice.
- **[INFERENCE]** Without dedicated AEC, any “listen while speaking” mode (full duplex or dictation during TTS) needs a LocalVQE equivalent. Muting the mic during TTS eliminates that requirement. It is the simplest real-time design that does not need STS.

## 5. Ideal voice setup (the lesson from Soto)

Three independent products show the same pattern:

1. **[FACT]** Sotto (evertjr/Sotto): “The app recommends a model based on your hardware during onboarding.” Its table lists 11 models (Whisper Tiny 39 MB … Large v3 1.5 GB; Parakeet v2/Ultra ~600–630 MB; Phonon-2 360 MB) downloaded on first use.
2. **[FACT]** speaktype PR #96: `DeviceCapability` uses `sysctl` to detect chip family/generation, performance cores, Neural Engine and RAM and derives a **0–1 tier**. Recommendations score use case (dictation/balanced/transcription), RAM headroom and an Intel-without-ANE penalty. The UI shows “Apple M3 Pro · 18 GB · Neural Engine”.
3. **[FACT]** Otonota: memory-based presets, **8 GB lite** (bundled engines + Whisper large-v3 + Qwen3.5 2B), **16 GB balanced** (+ medium Pro models), **24 GB+ max** (14B+). The engine list shows only what fits and includes an estimated peak memory budget.
4. **[FACT]** WhisperKit already does half of this: `recommendedModels()` + automatic download of the recommendation.

### Recommended Lumiere design **[INFERENCE]**

1. Detect chip/RAM/ANE/OS on the first screen (`HardwareProfile`).
2. Recommend **one** model to download (e.g. Parakeet Ultra ~595 MB if ANE+RAM allow; Whisper large-v3-turbo 626 MB for languages beyond the 25; bundled Tiny or macOS 26 SpeechAnalyzer for limited RAM). Download **only** that model, with progress and SHA-256; show SpeechAnalyzer as “zero download” where available.
3. Explain why (“capable Neural Engine · 16 GB · English+Portuguese”) and allow changes later in Settings. Never download a model silently (Benson's policy lesson: all downloads are explicit).

**[FACT]** No public source describes “Soto”'s specific internal onboarding in more detail than the three above; the cited READMEs document hardware-based recommendations.
