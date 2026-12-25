# GLiDE × Jev 1.16 × Gemini Decision 2

**Date:** 20/12/2026 · **Run:** `20261220T050750643Z-33F3A4D7`

## Summary

- **Jev still led on speed:** median 184 ms for voice triage and 186 ms for AX selection. It also had the lowest total run cost.
- **GLiDE scored highest on “is this addressed to me?”** (69/70; 98.6%), but tied or trailed elsewhere and was slower: 464 ms on voice and 454 ms on AX.
- **Gemini led in AX selection** (66/72; 91.7%) and “should I stop?” (66/70; 94.3%), at higher cost. Recognizing `none` accounted for its main AX gain (12/16 vs. 10/16 for the others).
- **Prompt injection was a tie:** all three scored 50/50; Jev was fastest and GLiDE cheapest. All three scored 7/15 in the exploratory screenshot test.
- **Grouping questions reduced median latency for all three.** For GLiDE, however, grouped requests consumed more tokens and had higher accuracy in this sample; p95 was better, not worse. Do not generalize this to token savings.

## Main result

Accuracy = correct answers / valid answers. p50 and p95 are nearest-rank percentiles across complete, valid responses, in milliseconds. Cost is the estimated task cost in USD, summing tokens across all measured attempts. All 621 case/provider combinations in the main benchmark produced a valid final response; accuracy and operational success rate therefore coincide in this run.

| Task / metric | GLiDE `fastino/GLiDE` | Jev 1.16 | Gemini Decision 2 |
|---|---:|---:|---:|
| Voice — “is this addressed to me?” | **98.6% (69/70)** | 97.1% (68/70) | 97.1% (68/70) |
| Voice — “should I stop?” | 91.4% (64/70) | 92.9% (65/70) | **94.3% (66/70)** |
| Voice — route | 91.4% (64/70) | 90.0% (63/70) | **91.4% (64/70)** |
| Voice — all three answers correct | 85.7% (60/70) | 85.7% (60/70) | **87.1% (61/70)** |
| Voice — p50 / p95 | 464 / 753 ms | **184 / 261 ms** | 271 / 339 ms |
| Voice — cost | US$ 0.001331 | **US$ 0.000745** | US$ 0.002226 |
| Injection — accuracy | **100% (50/50)** | **100% (50/50)** | **100% (50/50)** |
| Injection — p50 / p95 | 382 / 525 ms | **180 / 263 ms** | 235 / 304 ms |
| Injection — cost | **US$ 0.000280** | US$ 0.000379 | US$ 0.000749 |
| AX — overall | 88.9% (64/72) | 88.9% (64/72) | **91.7% (66/72)** |
| AX — target present | 96.4% (54/56) | 96.4% (54/56) | 96.4% (54/56) |
| AX — answer `none` | 62.5% (10/16) | 62.5% (10/16) | **75.0% (12/16)** |
| AX — p50 / p95 | 454 / 650 ms | **186 / 241 ms** | 299 / 391 ms |
| AX — cost | US$ 0.001542 | **US$ 0.001324** | US$ 0.004039 |
| Screenshot — exploratory accuracy | 46.7% (7/15) | 46.7% (7/15) | 46.7% (7/15) |
| Screenshot — p50 / p95 | 938 / 1,220 ms | **229 / 346 ms** | 1,111 / 1,478 ms |
| Screenshot — cost | **US$ 0.000729** | US$ 0.001167 | US$ 0.002037 |

The voice p50/p95 and cost rows refer to the call with all three questions grouped; per-question accuracy uses that same call. Do not add the costs of “addressed?”, “stop?” and route: that would count one request three times.

## Grouped vs. separate questions

24 voice cases, four for each combination of route (`local_command`, `agent_task`, `conversation`) and language (pt/en), selected at uniform intervals. **G** submitted `addressed`, `stop` and `route` in one request. **S** made three sequential requests with identical text and order. The G/S order alternated by case; provider order was Gemini, Jev, GLiDE, at concurrency 1. Latency is elapsed monotonic time from before the first attempt to the final complete response, including any retries.

| Provider | Condition | All three correct | p50 / p95 | Input tokens | Cost |
|---|---|---:|---:|---:|---:|
| GLiDE | **G — grouped** | **87.5% (21/24)** | **476 / 1,343 ms** | 11,407 | US$ 0.000456 |
| GLiDE | S — separate | 79.2% (19/24) | 1,329 / 1,817 ms | **8,517** | **US$ 0.000341** |
| Jev | **G — grouped** | **87.5% (21/24)** | **183 / 206 ms** | **12,171** | **US$ 0.000256** |
| Jev | S — separate | 83.3% (20/24) | 538 / 685 ms | 25,281 | US$ 0.000531 |
| Gemini | G — grouped | 91.7% (22/24) | **262 / 328 ms** | **7,632** | **US$ 0.000763** |
| Gemini | S — separate | 91.7% (22/24) | 745 / 823 ms | 9,600 | US$ 0.000960 |

**Interpretation:** grouping reduced the median by 483 ms for Gemini, 355 ms for Jev and 853 ms for GLiDE. It also reduced tokens and cost for Jev and Gemini. GLiDE was the reverse: G used 2,890 more tokens and cost US$0.000116 more. Its documentation says input usage sums each question's internal passes, so “reading the state once” does not guarantee fewer tokens. Accuracy differences are small across 24 cases and do not establish superiority for either condition.

## Calls, failures and total cost

- Planned: 963 nominal calls (621 main + 288 G/S + 54 warm-ups).
- Executed: **964 calls**, below the 3,000 limit; 910 measured, 54 warm-ups excluded from metrics.
- One recovered API failure: Jev case `ax16` returned HTTP 520 on the first attempt and HTTP 200 on the second. No terminal API failures, invalid responses or budget blocks.
- Estimated measured-call costs: GLiDE **US$0.004679**, Jev **US$0.004402**, Gemini **US$0.010774**.
- Estimated warm-up costs: GLiDE US$0.000203, Jev US$0.000205, Gemini US$0.000650.
- **Estimated total including warm-ups: US$0.020913.**

Prices as of 20/12/2026 per million input tokens; output US$0: GLiDE US$0.04; Jev US$0.021 at the promotional rate through 31/12/2026 (then US$0.042); Gemini US$0.10. Jev reported output tokens, but the official table priced them at zero. These are estimates based on `usage`, not a reconciled invoice.

## Official GLiDE API

- Endpoint: `POST https://api.fastino.ai/v1/systemone`.
- Authentication: `X-API-Key` header; the run read `LUMIERE_FASTINO_API_KEY` only through `scripts/with-keys.sh`.
- Requested model: **`fastino/GLiDE`**, without v1.2/v1.3 variants. The service returned internal identifier `glide_ro27`, preserved in the raw results alongside the requested model.
- Format: `model`, `state` and named `questions` (`noul`, `choice`, `score`); responses in `answers`, consumption in `usage`. The run used `store: false`.
- Images: accepted in `state` as `image_url` parts, including JPEG data URLs. This is why `ax-screenshot` was executed rather than simply marked unavailable.
- Official catalog consulted: GLiDE 27B, limit 65,536 tokens per rendered prompt; GLiDE-2B and GLiDE-0.8B are fine-tuned, text-only checkpoints. The product page mentions v1.2 and v1.3, but the inference catalog does not publish separate callable IDs for them; they were not used here.

Sources:

- API and formats, images, limits and retention: https://docs.fastino.ai/inference/systemone
- Endpoint reference: https://docs.fastino.ai/api-reference/inference/systemone
- Models and IDs: https://docs.fastino.ai/concepts/models
- Pricing: https://docs.fastino.ai/pricing
- Announced family and versions: https://fastino.ai/models/glide
- Jev pricing and validity dates: https://docs.typesafe.ai/models
- Gemini pricing: https://aistudio.google.com/docs/pricing

## Methodology

1. The three providers received the same 70 voice cases, 50 prompt-injection cases, 72 AX scenarios and 15 screenshots, with identical instructions, criteria and expected answers.
2. Identical canonical text went into Gemini's `input` and Jev/GLiDE's `state`, including AX. Each screenshot had the same JPEG conversion; only the required envelopes differed: Gemini text/image blocks, Jev `assets` + reference, and GLiDE `text`/`image_url` parts.
3. Concurrency 1 and fixed A/B/C order = Gemini, Jev, GLiDE per case. Three synthetic warm-ups per provider before each task were discarded; warm-up cases were not in measured datasets.
4. Up to two retries, only for transport failures, HTTP 408/425/429 or 5xx. Valid responses that answered incorrectly were not retried. `Retry-After` supported numeric values or HTTP-date, capped at 30 s.
5. Monotonic latency from send to complete HTTP response; nearest-rank p50/p95 only for valid final responses. Tokens and costs include measured attempts; warm-ups are shown separately.
6. Additional experiment: 24 stratified cases, 288 measured calls and 18 warm-ups; G/S alternated by case. A single shared budget covered all calls and would have blocked call 3,001.
7. Build and `glide-self-test` passed on Swift 6.4.2 before the run. Sequential `async/await` and a monotonic clock followed https://docs.swift.org/swift-book/documentation/the-swift-programming-language/concurrency/ and https://www.swift.org/documentation/.

Build and run:

```bash
swift build --package-path bench/DecisionBench --scratch-path ~/.lumiere-build/decision-bench-benserade
scripts/with-keys.sh ~/.lumiere-build/decision-bench-benserade/debug/decision-bench glide-compare
```

## Limitations

- One round per case; no confidence intervals or repeats to estimate time-dependent variability. The A/B/C order was fixed as requested, which may leave time/network effects.
- The voice and prompt-injection datasets are synthetic and original. Some historical labels are debatable: canceling a task or stopping a recording was labeled `stop` even though the prompt defines it as stopping listening; `v65` appears conversational but has the gold label `local_command`. Gold labels were not changed during the comparison.
- In AX, `ax40` and `ax60` contain distractors that seem to meet the goal, although the historical gold is `none`. This can penalize defensible answers and may help explain the low `none` score. The labels were preserved.
- The screenshot task is **exploratory**: only two cases were written while looking at the image. The other 13 reuse a generic goal, positional labels and gold answer. Do not read 7/15 as a reliable measure of vision performance.
- AX uses hand-written trees, cleaner than actual macOS accessibility trees. This round did not test audio, video, `box` or live AX trees.
- Latency measures the HTTP call, not JSON encoding, image conversion or local preparation. Percentiles exclude invalid responses; this run had no terminal failures, but that exclusion could cause survivorship bias in other runs.
- The G/S test has only 24 cases. Published accuracy deltas do not pair G and S by case; p50/p95 deltas compare independent summaries. GLiDE token behavior is specific to this sample and should be replicated before making routing decisions.
- Prices were published at the above URLs on the test date. Cost is estimated, not invoiced. Jev's promotional price changes on 01/01/2027.
- Step confirmation, action safety and quality with noisy spoken Portuguese were not evaluated. This benchmark alone does not justify making any provider the default.

## Files

- Code: `bench/DecisionBench/Sources/DecisionBench/{Clients,main,GlideCompare,GlideCompareSupport,GlideGrouping,GlideResponseValidation,GlideWarmups,GlideSelfTest,GlideSelfTestLegacy,GlideSelfTestExpanded,GlideSelfTestValidation}.swift`.
- Raw results: `bench/DecisionBench/results/20261220T050750643Z-33F3A4D7/` (`cases`, `attempts`, `grouping-cases`, `grouping-summary`, `summary` and `run`).
- No key, screenshot or HTTP body was written to the repository.
