# Decision providers: state of the evidence (19/12/2026)

Conventions: **[FACT]** = cited source; **[INFERENCE]** = my assessment. Prices are in USD per 1M input tokens unless otherwise specified. All prices are as reported in the providers' documentation or on their websites in December 2026.

## 1. The common primitive (“System One”)

Three independent APIs converged on the same pattern **[FACT]**: a request with **shared evidence** and a **map of typed questions**; tabular responses with calibrated probabilities and a `confidence` value per question; and **zero output tokens** for all three. Types: binary (`noul`/`predicate`), choice (`choice`), scale (`score`) and, where supported, bounding box (`box`). Independent questions are evaluated in parallel on the same evidence; latency stays nearly flat as more questions are added (Google AI Studio, Decisions API).

## 2. Comparison

| Provider | Endpoint | Model(s) | Types | Max. questions | Input/output price | Published latency | Auth |
|---|---|---|---|---|---|---|---|
| **TypeSafe Jev** | `POST https://api.typesafe.ai/v1/systemone` | `jev-latest` (text), `jev-preview` (with image/`box`) | noul, choice, score, **box** | — (unpublished) | **$0.042 / $0** (price in Benson's `JevClient.swift:44`) | 8–12 s client timeout | `Authorization: Bearer` + `TypeSafe-Danger-Zone-Images: true` with images |
| **Google Gemini Decisions** | `POST https://generativelanguage.googleapis.com/v1beta/decisions` (Developer API) or `aiplatform.googleapis.com/v1beta1/.../decisions` (Vertex, `X-Vertex-AI-LLM-Shared-Request-Type: priority` header for Priority PayGo) | `gemini-decision-2` / `-1` | noul, choice, score (**no `box`**) | **1–1,000**, 262,144-token window | **$0.10 / $0** (global; US/EU $0.11) | OpenRouter measured 0.12 s (AI Studio) / 0.27 s (Vertex) | `x-goog-api-key` |
| **OpenAI Decisions** | `POST https://api.openai.com/v1/decisions` | `gpt-6-luna` (only GA model) | `predicate`, `choice`, `score` (**no `box`**) | **1–400** (up from 200) | **$0.10 / $0** (discounted caching; eligible for ZDR/HIPAA) | ~10× faster than Responses (OpenAI); OpenRouter measured 0.16–0.19 s | `Bearer` |
| **OpenRouter Decisions** | `POST https://openrouter.ai/api/v1/decisions` | `google/gemini-decision-2`, `openai/gpt-6-luna-decisions`, `liquid/d1.2`, Cloudflare Clef, Inception Mercury Decide, TypeSafe Jev… | Judgments (noul/choice/score/box/multi_choice) **+ extractions** (`extract_*`, `multi_extract_*`): 16 types in one request | Depends on model | Varies (typically $0.10) | Per-provider latency chart on the model page | `Bearer` (one OpenRouter key) |

Sources: Google AI Studio (`aistudio.google.com/docs/decisions-api`, `learn/getting-started-with-gemini-decisions-api`), OpenAI Developers (`/api/docs/guides/decisions`), OpenRouter docs (`/docs/guides/features/decisions`, model pages), Benson (`Sources/Jarvis/Brain/JevClient.swift`).

## 3. Differences that matter

### 3.1 Input field: `state` vs. `input` vs. `input`

- **[FACT] TypeSafe/OpenRouter:** content goes in **`state`** (text/JSON/images); questions are a map: `{ "key": { "type", "instructions", "criteria" } }`.
- **[FACT] Google:** **`input`** takes a string or text/image/audio/video/PDF content blocks (Interactions API schema); questions use the same keys. Inline audio is accepted (Benson's case: actual 16 kHz WAV).
- **[FACT] OpenAI:** **`input`** takes a string or an array of messages/tool calls/outputs plus `input_json`, but questions are an **ordered array** with a `name`; answers come **in the same order**, not by key.
- **[INFERENCE]** Lumiere's `DecisionProvider` should normalize to a `state` map with named keys internally and translate for each provider. Google/OpenAI call the field `input`; TypeSafe/OpenRouter call it `state`.

### 3.2 Types and bounding boxes

- **[FACT] `box`** (normalized `[x,y,w,h]` rectangle) exists only in **TypeSafe Jev** (and on OpenRouter for models that serve it). Benson uses `jev-preview` with a `screen_img` asset to locate an element; without Jev, targeting falls back to OCR+AX (§4 of `benson.md`).
- **[FACT] None of the other three publishes `box`**; Google Decision 2 and OpenAI Luna only offer noul/choice/score.
- **[INFERENCE]** `box` cannot be required by the `DecisionProvider` contract; it is an extra Jev capability. The contract should be “always noul/choice/score; optional box with OCR/AX fallback.”

### 3.3 Limits and calibration

- **[FACT]** Google: up to **1,000 questions** per request, **262,144-token** window, 2–255 options/levels. Decision 1 returns noul in [0.01, 0.99]; Decision 2 covers [0, 1]. **Do not hard-code [0.01, 0.99] in the parser**; recalibrate thresholds when changing versions (Google docs).
- **[FACT]** OpenAI: up to **400 questions** (200 in beta), 2–255 choices, scores with 2–10 levels; any question can return `refusal` without failing the others.
- **[FACT]** OpenRouter rejects requests with **400 before charging** if the model does not serve the requested type (capability errors): a fast, free failure.
- **[FACT]** TypeSafe: `score`/`choice`/`noul` are documented on its public page; Benson's code lists $0.042/1M; **no public question limit** was found in this study.

### 3.4 Authentication, keys and cost

- **[FACT]** Four schemes: Jev `Bearer` (+ image header), Google `x-goog-api-key` (Developer API) or Vertex IAM, OpenAI `Bearer`, and one OpenRouter `Bearer` for all models.
- **[FACT]** Benson keeps keys in Keychain (`jev_api_key`, `gemini_decision_api_key`, …); a missing key silently disables the accelerator (`benson.md §3`).
- **[INFERENCE]** Lumiere (BYOK by design) should treat keys as optional and independent: a missing key disables acceleration, never presenting a user-visible error. One OpenRouter key can cover several providers, which makes setup easier.

## 4. Who already uses what (evidence)

- **[FACT] Benson:** Jev `jev-latest` (triage/injection/AX choice) + `jev-preview` (`box`); Gemini Decision 2 with native audio is the first choice, Jev text the fallback. See the cascade in `JarvisOrchestrator.swift:6073`.
- **[FACT] Freefall:** configurable decision backend (`--decider openai:gpt-6-luna`, TypeSafe, generic structured output or offline heuristic). The README reports **736 ms (5 judgments, OpenAI Decisions) vs. 2,619 ms (first text, Responses API)**.
- **[INFERENCE]** The two independent products converge on fast typed decisions as a layer distinct from the generative planner: precisely the Lumiere Plan's premise that “the large model only plans.”

## 5. Design recommendation for `DecisionProvider` **[INFERENCE]**

1. **Common minimum contract:** `noul`/`choice`/`score` on `state` evidence (named map), calibrated confidence, zero output tokens. `box` is optional (only Jev today).
2. **Fallback order** (following Benson, the most complete deployment): Gemini Decision 2 (real audio when available) → Jev (text/`box`) → OpenAI Luna → local heuristics. Without a key, return `nil` and let the main loop continue. Decisions **accelerate** it, never block it.
3. **Thresholds belong in code**, not the prompt (Benson: side chatter <0.25; sleep ≥0.78; injection ≥0.72). Recalibrate when changing models (Google docs: Decision 1→2 changes the noul range).
4. **Account per turn:** log input tokens and estimated cost (Benson already does this in `recordJevUsage`/`recordGeminiDecisionUsage`); cache prompts when supported (OpenAI).
5. **Cheap capability check:** before building a request, verify the chosen model serves the types (copy OpenRouter's fail-fast behavior; use a static capabilities table in the client).
6. **Offline first:** fall back to local rules such as Freefall's. Stop/pause decisions must never depend on the network.
