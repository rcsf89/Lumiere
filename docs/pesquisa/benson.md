# Benson: architecture study (19/12/2026)

Reference: github.com/kenveroworks/benson (MIT, Copyright © 2026 Kenvero).
Conventions: **[FACT]** = verified in source, cited as `file:line`; **[INFERENCE]** = my interpretation without a direct source.

## 1. What it is

- **[FACT]** Native macOS voice-and-vision app (Apple Silicon, macOS 14+, Swift 6), BYOK, local STT by default. `README.md`: “native macOS (Apple Silicon, macOS 14+) voice and vision desktop agent built in Swift 6… listens 100% locally ($0 voice API fees), controls your Mac with your own API keys (BYOK)”.
- **[FACT]** Only package dependency: FluidAudio `from: "0.18.4", traits: []` (`Package.swift:15`). FluidAudio is Apache 2.0 (`README.md`: “FluidAudio: Apache License 2.0”).
- **[FACT]** Main model recommended in the README: Claude Haiku 5.5 (Anthropic directly or via OpenRouter `anthropic/claude-haiku-5-5`); also GPT-6 Luna (OpenAI). Gemini Decision 2 is an “optional helper only, not a supported main brain yet” (`README.md`, Features).

## 2. Agent loop: `Sources/Jarvis/Brain/JarvisOrchestrator.swift` (7,727 lines)

An `@MainActor` monolith (`JarvisOrchestrator.swift:255`), structured in tiers:

### Entry: `handleUserCommand(_:fromOpenSession:untrustedOrigin:)` `:1203`

- **[FACT]** Cheap filters run first: a direct sleep command (`isDirectSleepCommand`) puts it to sleep immediately; trivial open-mic fragments (`isTrivialOpenSessionNoise`: “or”, “um”, just “Jarvis”) are ignored at $0 (`:1210-1218`, text verified).
- **[FACT]** Cancels previous work (`cancelActiveWork()` `:1255`), stops TTS, clears the steering queue and only then launches `runCommandPipeline` as an `@MainActor Task` with a `taskID` (`:1275-1300`).
- **[FACT]** An untrusted origin (`untrustedOrigin: true`, e.g. a model-written follow-up) forces `sessionWebTainted = true`; the user's command seeds allowed hosts (`extractHosts`) (`:1268-1273`).
- **[FACT]** Reuses speculatively warmed perception (`warmPerceptionTask`/`warmPerceptionMeta`, `matchingDraft`) when the user's final words exactly match the prediction (`:1240-1255`).

### Pipeline: `runCommandPipeline` `:1577`

1. **Tier 0: local zero-LLM fast path** (`tryLocalFastPath` `:3322`, comment `:1610` “Zero-LLM Instant Local Fast-Path (<35 ms, $0)”): instant commands (open app/site, live scroll, page shortcuts, find, dictate) without a model. Returns at `:1620-1640` if `fastPath.reply` exists.
2. **Provider routing** (`resolveProviderRoute()` `:5900`): chooses a model by tier (`fast`/`vision`/`deep`; `LLMTypes.swift:4-6`: luna/haiku-5.5/custom; terra/haiku; sol/sonnet-5.5) and reasoning effort. No key produces an error directing the user to Settings (`:1647-1658`).
3. **Tier 1–3 streaming loop:** the LLM streams `ActionStep` steps. `LiveStreamBatchRunner` (`:4407`, `drainLoop` `:4472`) executes each step **as soon as it is complete**, with deterministic cancellation (“Zero Double-Execution & Zero Zombie Clicks”, `:4270`). Each step passes `SafetyGate` before execution (`executeBatch` `:4844`, `executeSingle` `:5208`).
4. **Post-action verification:** screen hash (OCR/`previousScreenHash`, `unchangedScreenStreak`), post-click ROI (`verifyPostClickROIChange` `:6185`), repetition detection (`repeatActionStreak`, `recentActionSignatures`), escalation to deep model when stuck (README, “Deep Model Escalation”).
5. **Undo:** `ActionJournal` (`Brain/ActionJournal.swift`, 668 lines) records reversible effects (`switchedFromApp`, `openedURL`, `typedText`, `replacedSelection`, `modifiedClipboard` `:16-22`) and exposes “undo all of that” plus a `↩ Undo` chip. `undoLastTask()` is in `JarvisOrchestrator.swift:577`.

### Interruption and steering (real time)

- **[FACT]** `emergencyStop` (`:1446`), `sleepListening` (`:1481`), hardware kill switch via `InputInjector.startHardwareMonitor()` (CGEvent tap; README: `"STOP"`, `Option+Esc`, `Esc × 2` or mouse movement).
- **[FACT]** `injectSteeringNote` (`:1319`): clarification/redirection **without terminating** the running task. Wakes an active `wait_ms`, shows “Noted: …”, and runs background triage only with a decision key. Explicit spoken STOP triggers immediate `emergencyStop`.
- **[FACT]** Speculative draft: while the user is still speaking (~190 ms acoustic pause), Benson prepares perception + LLM draft (`startSpeculativeDraft` `:747`, `warmTurn1Perception` `:1027`) and pre-opens the likely app/site. If the final speech differs, it cancels everything (`cancelSpeculativeDraft` `:1016`).

### Session and context

- **[FACT]** Rolling session compaction prunes screenshots that expire under the cache TTL (`compactAndPruneSession` `:3141`, called at `:1660-1670` on `cacheTTLSeconds` expiration).
- **[FACT]** Persistent session web taint: untrusted content marks the session and restricts shell/AppleScript/CDP and fetches to new hosts (`sessionWebTainted` `:1269`; details in §5).

## 3. Decision accelerators

Two parallel clients share an internal API (`JevVoiceTriage`, `JevChoiceResult`, `JevInjectionCheck`): `Brain/JevClient.swift` (332 lines) and `Brain/GeminiDecisionClient.swift` (354 lines). Both are **entirely optional**: without a Keychain key they return `nil`, and `JarvisOrchestrator` follows the normal path.

### Jev (TypeSafe System One): `JevClient.swift`

- **[FACT]** Endpoint `POST https://api.typesafe.ai/v1/systemone`, auth `Authorization: Bearer <key>`, `TypeSafe-Danger-Zone-Images: true` header for images (`:286-300`). Price stated in code: `$0.042 / 1M input, $0.00 output` (`:44-48`, `inputCostPerMillionUSD = 0.042`). 8 s/12 s timeout via `LLMNetworking.makeHardenedSession`.
- **[FACT]** Four uses, one per method:
  1. `classifyVoiceUtterance` (`:66`): open-mic triage; `state = {assistant_name, active_app, heard_speech}`; `noul` questions `addressed_to_assistant` and `wants_sleep`, model `jev-latest`.
  2. `screenForPromptInjection` (`:110`): `noul` `has_injection` on external text (web/screen), truncated to 4,000 characters, minimum 24.
  3. `locateUIElementBox` (`:145`): `box` via `jev-preview` + assets (`screen_img` base64 JPEG), normalized `[0,1]` rectangle with `confidence` (`buildVisionBoxRequestBody` `:215`).
  4. `chooseBestAXNode` (`:165`): semantic `choice` over AX nodes (max. 40, redacted titles) with explicit `none` criterion.
- **[FACT]** Derived thresholds: `isLikelySideChatter = addressedToJarvisProb < 0.25 && wantsSleepProb < 0.5` (`:10`); `wantsSleep = wantsSleepProb >= 0.78` (`:11`); `isSuspicious = injectionProb >= 0.72` (`:37`).
- **[FACT]** Failure defaults: `addressedToJarvisProb ?? 1.0` (assumes speech addresses the agent), `wantsSleep ?? 0.0`, `injectionProb ?? 0.0`. A network/parse failure **never blocks** the main flow.
- **[FACT]** Tolerant parser: `extractNoul` clamps to [0,1]; `extractBox` accepts nested or flat `box` and requires `w,h > 0.001` (`:272-288`); `extractChoice` defaults confidence to 0.5.

### Gemini Decision 2: `GeminiDecisionClient.swift`

- **[FACT]** Endpoint `POST https://generativelanguage.googleapis.com/v1beta/decisions`, auth `x-goog-api-key: <key>` (`:300-310`), model `gemini-decision-2`, price `$0.10 / 1M input, $0 output` (`:13-14`). Uses **`input`** instead of `state` (`buildTextDecisionBody` `:210-218`).
- **[FACT]** Same three question types as Jev (triage, injection and AX choice; max. 40 elements, injection input truncated at 6,000 characters), **plus native audio**: `classifyVoiceUtterance` accepts actual mic audio as 16 kHz WAV (44 B–4 MB) to detect tone (`:100-135`). Caches the wire format (`FormatCache`: `contentBlocks` → `inlineDataParts` → `textOnly`, 600 s cooldown after 3 consecutive text-only rejections, `:24-86`); falls back only on HTTP **400** (`:250-270`).
- **[FACT]** Reuses Jev parsers (`extractNoul`/`extractChoice` delegate to `JevClient`, `:235-243`); `parseDecisionsJSON` reads `usageMetadata` (Gemini default) before `usage` (`:220-233`).

### Integration into the loop (`JarvisOrchestrator.swift`)

- **[FACT]** Priority: Gemini first, Jev second. `runDecisionTriageIfEnabled` (`:6073-6105`) calls Gemini with audio; on `nil` it tries text-only Jev. The key is read from Keychain each turn (`:2089-2091`, `:1342-1344`).
- **[FACT]** Triage occurs only in open-mic sessions (`fromOpenSession && !untrustedOrigin`, `:1664`). `isLikelySideChatter` skips the turn without calling the main LLM; `wantsSleep` puts it to sleep.
- **[FACT]** AX selection loop (`:7607-7622`): Gemini `chooseBestAXNode` → on `nil`, same call to Jev; only when exact text/OCR matching fails.
- **[FACT]** Injection screening (`:7629-7645`): Gemini then Jev; `recordGeminiDecisionUsage`/`recordJevUsage` (`:7583-7600`) track usage and estimated input-token cost.
- **[FACT]** Active-provider connection warm-up (`prewarmActiveProvider` `:389-405`).
- **[INFERENCE]** An optional accelerator that silently returns `nil` on failure is Benson's most useful pattern for Lumiere: no path depends on a decision model; it only accelerates or replaces expensive judgment.

## 4. Screen targeting: `Hands/ScreenVisionEngine.swift` (3,328 lines) + `Hands/AccessibilityEngine.swift`

### Capture

- **[FACT]** `ScreenCaptureKit` via persistent `SCStream` and a zero-copy ring buffer (`LiveRingStreamOutput` `:321`, `startLiveBuffer` `:555`): 2 FPS while awake but idle → 12 FPS dynamically during action/settling (`setActingHighFPS` `:660`). Comment `:553`: “~8 MB RAM while awake -> ~1 ms grab!”.
- **[FACT]** SCStream `.idle` events confirm the screen is unchanged without OCR/JPEG (zero idle work) (`isScreenConfirmedUnchanged` `:489`); fast display hash for diff (`currentRingHash` `:2630`).
- **[FACT]** Automatically retargets the display containing the active window/cursor (`retargetLiveDisplayIfNeeded` `:908`); the filter can be updated without recreating the stream (`refreshLiveFilter` `:1137`).
- **[FACT]** On-demand capture: active context, active window, 640×640 1:1 Retina crop on retries or “this” queries (`captureActiveContext` `:1488`, crop `:1885`), aspect-preserving dimensions (`aspectPreservingPixelSize` `:503`), cold screenshot fallback via `SCScreenshotManager` equivalent (`:2649`).

### OCR and anchoring

- **[FACT]** `VNRecognizeTextRequest` (Vision) on a single line per capture (`recordOCRSnapshot` `:1251`, `textLineRects` `:2409`); `findSubstringRect` tries fast OCR first, full request second (`:2453`); `detectRectangleRect` for visual targets (`:2549`).
- **[FACT]** Image redaction reuses the same OCR observations (no double OCR): `redactImageUsingObservations` `:1362`, `redactWithDirtyROI` `:1446`, `applyMasksAndReencode` `:2114`.
- **[FACT]** Waits for the screen to settle after an action (`waitForScreenSettle` `:2198`, `waitForScrollSettle` `:2326`); the loop never acts on a stale frame.

### AX tree: `AccessibilityEngine.swift` (2,100+ lines)

- **[FACT]** BFS using role-ranked priority queues (6 FIFO buckets, `:897-945`): collects nodes from the focused window and overlay/menu bar roots (`collectOverlayRoots` `:824`), up to an element cap.
- **[FACT]** Point hit-testing (`hitTestElementDetailed` `:1337`), policy-controlled reading of selection/clipboard (`shouldReadSelectionContext`/`shouldReadClipboardContext` in `JarvisOrchestrator` `:6246-6265`), native menu traversal with direct invocation (`ax_menu`, `:1500-1622`), `press`/`setValue`/`backgroundPress` (`:1675-1856`).
- **[FACT]** Secure fields and blocked apps never enter the snapshot: `captureSecureFieldRects` `:1251`, `blockedAppReason` `:2062`, `computeBlockedApplications` in the vision layer (`ScreenVisionEngine:2662`: apps excluded by Privacy Shield are “NEVER captured in live SCStream frames or screenshots”).
- **[FACT]** Targeting fallback in `JarvisOrchestrator`: exact AX text → OCR snap → Jev `box` → semantic decision choice (`:5575-5596` Jev box with secure rectangles masked; `:7607-7622` AX choice).

## 5. Security and privacy

### `Security/SafetyGate.swift` (1,130 lines)

- **[FACT]** The Swift OS gate “cannot be bypassed by LLM prompt injection” (`:46-55`, docstring). Structure: `SafetyRisk {reason, summary, preview, hardBlocked, targetRect, allowSessionRemember, fullPayload}` (`:6-43`).
- **[FACT]** Hard blocks (cannot be overridden by voice confirmation): credential theft, with patterns for `secret dump-keychain`, `.ssh/id_`, `.aws/credentials`, `.kube/config`, browser cookies; tampering with its own defaults (`com.kenveroworks.benson.byok`, `jarvis.confirmdestructive` etc., `:76-103`); self-interaction with its own UI; macOS security dialogs; unsafe URL schemes.
- **[FACT]** Silent read-only shell allowlist (`ls, pwd, date, uptime, cal, df, sw_vers, whoami, echo, wc, which` `:108-110`) **only** without web taint or metacharacters. Dangerous substrings (`|sh`, `.ssh`, `.env`…) cause blocking (`:113-…`).
- **[FACT]** Confirmation expires after 15 s (`confirmationTimeoutSeconds` `:59`). The “this session” allowlist is keyed by SHA-256 of `(reason|summary|payload)` (`sessionAllowKey` `:67-72`), but **never** remembers web-tainted/high-privilege payloads (`allowSessionRemember=false`, `:17-19`).
- **[FACT]** Normalizes quoting, slashes and AppleScript continuations before matching to counter obfuscation (`:50-52`); evaluates actual AX-resolved titles/apps/bundle IDs, not LLM labels (`:54`).

### `Security/PrivacyRedactor.swift` (496 lines)

- **[FACT]** 100% local. O(n) ASCII-byte prefilter (~50 ns, zero false negatives claimed) skips ~99.5% of UI text (`:9-15`, `scanSecretHint` `:88-…`).
- **[FACT]** One fused regex in a single pass: PEM, URLs with credentials, `sk-…` keys (OpenAI/Anthropic/OpenRouter/Stripe), GitHub/GitLab/HF/npm/PyPI/Google/Vercel/AWS/Slack/Groq/xAI tokens, `Bearer/Basic` headers, JWTs, SSNs (`fusedSecretRegex` `:21-47`).
- **[FACT]** Luhn card scanner (gated on ≥13 digits) (`:49-51`, docstring `:12`).
- **[FACT]** Single-pass OCR helper (`redactImageWithObservations`) eliminates duplicate OCR (`:13`).
- **[FACT]** BYOK keys only in Keychain: service `com.kenveroworks.benson.byok`, accounts `openai_api_key`, `anthropic_api_key`, `custom_api_key`, `jev_api_key`, `gemini_decision_api_key`, `groq_api_key` (`KeychainStore.swift:20-32`).

## 6. Voice stack (`Audio/`)

Selectable `STTProviderMode` (`CloudSTTClient.swift:9-16`): `appleLocal`, `earlybird`, `parakeet`, `openAI`, `groq`. All local modes cost $0; cloud only refines the transcript (reusing an existing saved key).

| Component | File | Verified finding |
|---|---|---|
| Earlybird-29M | `Audio/EarlybirdEngine.swift` (3,447 lines) | Fast streaming trigger: updates every 80 ms (1,280 samples) with per-word confidence (`:15-45`); Montaigne/Moonshine family, MIT (`README` Earlybird/Moonshine license) |
| Parakeet Ultra (ANE) | `Audio/ParakeetLocalSTT.swift` (857 lines) | `parakeet-tdt-0.6b-ultra` via FluidAudio CoreML/ANE, int8; serialized actor avoids double allocation (~600 MB), `unload` drops to ~45 MB idle (`:36-45`); separate English v2 variant (`:7-33`) |
| Apple Speech | `Audio/ModernSpeechEngine.swift` (318 lines) | `SpeechAnalyzer` on macOS 26+ (`@available(macOS 26.0,*)` `:20`), automatic macOS 14–15 fallback; $0 |
| Silero VAD | `Audio/SileroVADController.swift` (470 lines) | `FluidAudio.VadManager` CoreML; loads **only** from local cache on launch (no silent downloads), explicit download in Settings; lock-free state to avoid blocking the audio tap (`:8-15`); hysteretic RMS VAD fallback |
| Smart Turn v3.2 | `Audio/SmartTurnController.swift` (543 lines) | ~16 MB CoreML, opt-in/off by default; end-of-turn prosody over last 8 s/128k samples at 16 kHz; `p >= 0.5` = finished; fails open (`nil`) to silence timers (`:7-15`) |
| LocalVQE (AEC) | `Audio/SpeechEnhancerController.swift` (841 lines) | `FluidAudio.LocalVqeManager` v1.3, real-time 16 ms, CPU-only, opt-in; echo cancellation with system audio loopback (Core Audio Process Tap, macOS 14.2+); 0% CPU when disabled/no headphones/reference RMS <0.002 (`:14-25`) |
| Speaker ID | `Audio/SpeakerVerifierController.swift` (929 lines) | Optional `wespeaker_v2` ~8 MB on macOS 15+; stores only ~1 KB fingerprint, no raw audio (README) |
| Cloud refinement | `Audio/CloudSTTClient.swift` (376 lines) | OpenAI `gpt-4o-mini-transcribe` or Groq `whisper-large-v3-turbo` (~150–300 ms) as optional refinement (`:13-16`) |
| Audio orchestration | `Audio/WakeAndSTTManager.swift` (5,156 lines) | Power-of-two 16 kHz PCM ring buffer (262,144 samples ≈16.4 s, 512 KB) `:18-40`; wake word, open session, barge-in, live dictation |
| Offline TTS | `Audio/DarianTTSPlayer.swift` (635 lines) | Standalone Darian Voice binaries (pico/nano/clear, 24 kHz mono) **not bundled in Git**; manually placed in `Resources/Darian/` (`:1-33`, README “optional offline voice replies”) |
| System loopback | `Audio/SystemAudioLoopback.swift` (518 lines) | System audio capture for echo-cancellation reference and on-demand “listening” (`JarvisOrchestrator` `:6211`) |

- **[FACT]** Consistent philosophy: everything opt-in with explicit downloads, zero RAM/CPU use while disabled, fail open to the previous simpler mechanism (repeated in Silero, Smart Turn, LocalVQE and Parakeet).

## 7. MCP server: `MCP/JarvisMCPServer.swift` (814 lines)

- **[FACT]** Dependency-free stdio MCP in pure Swift, protocol `2024-11-05`, server `benson-macos` v0.5.0 (`:7-16`). Launched via `Benson --mcp` (README, “Hardened MCP server”).
- **[FACT]** NDJSON loop capped at 4 MB/line (`-32600` errors without freezing); reads on a background queue while pumping `RunLoop.main` to avoid deadlocking `@MainActor` handlers (`:20-35`, `:56-115`).
- **[FACT]** 10 `benson_*` tools (legacy `jarvis_*` aliases still accepted): `desktop_context`, `screenshot`, `click`, `type`, `hotkey`, `scroll`, `open_app`, `open_url`, `web_search`, `fetch_url` (`tools/list` `:188-189`, handlers `:636-741`). All go through the app's `SafetyGate`/Privacy Shield.
- **[FACT]** JSON-RPC methods: `initialize`, `tools/list`, `tools/call` (dispatch `:175-560`).

## 8. Ideas worth adapting

1. **[INFERENCE]** Optional, degradable decision accelerator: `nil` without a key, silent fallback, conservative thresholds in code (0.25/0.78/0.72); cascade from Gemini with audio to text-only Jev.
2. **[INFERENCE]** Zero-LLM tier 0 + streaming step-by-step pipeline: instant local commands; execution while the model is still writing. Directly aligned with the Plan's “<1 s” goal.
3. **[INFERENCE]** Speculative perception during speech (prewarming + draft cancellation) and steering without restarting.
4. **[INFERENCE]** SCStream ring buffer with zero work at `.idle` and a 12 FPS boost during action; wait for settling before acting.
5. **[INFERENCE]** OS-level SafetyGate (not a prompt) with hard blocks, persistent web taint and timed confirmations: central design to reimplement in Lumiere.
6. **[INFERENCE]** Voice entirely opt-in, no silent downloads, layered fail-open behavior (Silero→RMS, SmartTurn→silence, Parakeet→Earlybird), 0% CPU when disabled.
7. **[INFERENCE]** Reversible action journal (`ActionJournal`) as the foundation for undo in LumiereCore.

## 9. MIT code that can be reused (with attribution)

- **[FACT]** MIT repository (Copyright © 2026 Kenvero, `LICENSE`). Reuse requires retaining the copyright notice and license text in substantial copies.
- **[INFERENCE]** Natural candidates (reimplement the idea rather than copying the monolith): `JevClient.swift`/`GeminiDecisionClient.swift` (`extractNoul/Choice/Box` parsers, audio FormatCache), `PrivacyRedactor.swift` (fused regex + ASCII prefilter + Luhn), `SafetyGate.swift` (hard-block patterns and allowlist), `KeychainStore.swift`, `JarvisMCPServer.swift` (stdio loop + line cap), `SmartTurnController`/`SileroVADController` headers (SHA-256-verified download policy).
- **[FACT]** Dependencies have their own licenses: FluidAudio Apache 2.0; Earlybird-29M/Moonshine MIT; Smart Turn v3.2 BSD-2-Clause (declared in `SmartTurnController.swift:7`); Darian Voice MIT but the external binary is not versioned.
- **[INFERENCE]** `JarvisOrchestrator.swift` (7,727 lines) and `WakeAndSTTManager.swift` (5,156 lines) are examples of how **not** to factor code: `@MainActor` monoliths that are hard to port. Copy patterns, not files.
