# Low reasoning effort: GPT-6 Luna, free-tier Gemini and each generator's minimum

Date: 20/12/2026. Measurements: result files kept outside the repository (QuebraGalho, 35 of 40 calls) and a second file (Gemini, 2 of 20 calls). Planner prompt: the application's actual request body, 2,927 system characters plus 3,910 user characters. Short prompt: “escreva uma lista de compras com 10 itens”.

## 1. What each generator sends and the minimum the API accepts

| Generator | Before | Now (default) | Minimum accepted, per official documentation | On API refusal (400) |
|---|---|---|---|---|
| OpenAI-compatible (QuebraGalho `gpt-*`, OpenAI) | `reasoning_effort: low` on QuebraGalho only | `none` | `none`/`minimal` depend on the model; all reasoning models accept `low` | Try `low`, then omit the field |
| OpenAI-compatible (QuebraGalho `muse-ember-1.1` and others) | `low` | `low` (measured: `none` is slower) | Same as above | Try without the field |
| OpenAI-compatible (Ollama, LM Studio, OpenRouter) | Nothing | Nothing | Not applicable | Not applicable |
| Gemini | Nothing (server decides) | `generationConfig.thinkingConfig.thinkingLevel: "minimal"` | Flash-Lite 3.1/3.5 already default to `minimal`; models before Gemini 3 return an error for `thinkingLevel` | Try without the field |
| Anthropic (and QuebraGalho in Anthropic format) | Nothing | `output_config.effort: "low"` | Claude 5.5's lowest effort is `low`; `thinking: disabled` returns 400 | Try without the field |
| ChatGPT subscription | Nothing | `reasoning.effort: "none"` | Same as OpenAI | Try `low`, then omit the field |

Each refusal is cached per model: only the first call incurs the extra attempt. An effort explicitly requested by the call (`GenerationRequest.reasoningEffort`) is never substituted or retried.

Pages consulted:
- OpenAI reasoning guide: https://platform.openai.com/docs/guides/reasoning
- Gemini thinking: https://ai.google.dev/gemini-api/docs/thinking
- Claude effort: https://docs.claude.com/en/docs/build-with-claude/effort
- Swift concurrency and `Sendable`: https://docs.swift.org/swift-book/documentation/the-swift-programming-language/concurrency/

## 2. QuebraGalho speed (3 requests per case; with 3 samples the p95 is the maximum)

Times are in seconds; “first word” runs from request submission to first text.

| Model | Effort | Request | First word (median / p95) | Total (median / p95) |
|---|---|---|---|---|
| gpt-6-luna | `none` | planner | 1.32 / 5.61 | 1.87 / 5.67 |
| gpt-6-luna | `none` | short | 1.45 / 2.56 | 2.36 / 3.36 |
| gpt-6-luna | `minimal` | planner | 3.46 / 5.14 | 3.46 / 5.29 |
| gpt-6-luna | `minimal` | short | 2.60 / 2.67 | 3.38 / 3.94 |
| gpt-6-luna | default | planner | 2.87 / 3.46 | 3.06 / 3.58 |
| gpt-6-luna | default | short | 1.74 / 4.11 | 3.18 / 5.15 |
| muse-ember-1.1 | `low` | planner | 2.37 / 2.51 | 2.41 / 2.54 |
| muse-ember-1.1 | `low` | short | 1.81 / 3.71 | 1.92 / 3.83 |
| muse-ember-1.1 | `none` | planner (2 requests) | 6.33 and 9.72 | 6.41 and 9.80 |
| muse-ember-1.1 | `none` | short (1 request) | 2.66 | 2.67 |
| mistral-5-flash | `low` | both | No response: HTTP 503 "all combo targets unavailable" and one in-stream error | — |

Interpretation:
- GPT-6 Luna with `none` was fastest on QuebraGalho: 1.3 s to first word on the planner, against 2.4 s for muse-ember `low`. The sample has a long tail (5.6 s in 1 of 3), so the good median is not a guarantee.
- `none` is not best for every model: for muse-ember it performed worse (6 to 10 s) than `low` (1.9 to 2.4 s). Hence the per-model default (`gpt-*` gets `none`; all other QuebraGalho models get `low`).
- GPT-6 Luna's `minimal` was slower than `none` and no better than the default. Do not use it.
- Luna is not faster than Gemini 3.1 Flash-Lite (below), which was close to 0.8 s.

## 3. Gemini free tier

Measured with the real planner prompt, `thinkingLevel: "minimal"`, 1 request each:

| Model | First word | Total | Result |
|---|---|---|---|
| gemini-3.1-flash-lite | 0.81 s | 1.07 s | HTTP 200 |
| gemini-3.5-flash-lite | 1.00 s | 1.07 s | HTTP 200 |

A sample of 1 shows that the API accepts the field and indicates the order of magnitude; it does not establish a median. I compared this with the Jev-only study (p50 of 590 ms for 3.1 Flash-Lite): they are consistent given the fresh connection and the 3,000-token prompt.

Free-tier limits (Gemini API limits page, https://ai.google.dev/gemini-api/docs/rate-limits, now at aistudio.google.com/docs/rate-limits):
- Requests per minute, requests per day and tokens per minute for Gemini 3.1 Flash-Lite and 3.5 Flash-Lite: **not found**. On the date of the study, Flash-Lite appeared only in the Batch queued-token tables (paid tiers 1 to 3; no free-tier column). The requests-per-minute, daily request and tokens-per-minute tables covered only other models (e.g. Transcribe, Live, Nano Banana). The page directs users to the AI Studio dashboard to view their project's actual limits (https://aistudio.google.com/rate-limit).
- Data: on the free tier, Google may use content to improve products and human reviewers may read it (except in the EEA, Switzerland and the UK). Not on the paid tier. Source: https://ai.google.dev/gemini-api/terms (now redirects to aistudio.google.com/docs/terms; the text says human reviewers may read the content).
- Practical effect: screen and speech content the planner sends to free-tier Gemini may be read and used for training. For everyday use this is a product decision; the app should not send sensitive data via this route.
- To see the account's actual limit, use AI Studio's “Rate limit” tab (project usage dashboard). I cannot read it via an API key.

## 4. Application changes

- `effort=<valor|none|?>` at the end of the `planner call` line (and for direct writing): `none` when no effort was sent, `?` when the call ended before the provider responded (timeout or error).
- Defaults: see table 1.
