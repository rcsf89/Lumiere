# Jev 1.16 latency measured in `DecisionBench`

**Date:** 19/12/2026 · **Code:** `bench/DecisionBench/` (new `latency` mode, separate package; root package untouched) · **Provider:** Jev 1.16 (`jev-1.16.0`, `POST https://api.typesafe.ai/v1/systemone`), HTTP/2

Context: Jev 1.16 is the default decision provider for now. The goal is for Lumiere to respond almost instantly, like Skydive. Earlier curl measurements (HTTP/2, development Mac): ~5 ms ping, 15–20 ms TLS, only 20–40 ms saved by connection reuse, 175–225 ms TTFB; `api.us.typesafe.ai` was slower (370 ms on a new connection). This study breaks down that time and tests grouping questions, AX list size, connection reuse, hedging, speculative decisions and the server floor.

## Reproduction

```bash
scripts/with-keys.sh swift run --package-path bench/DecisionBench decision-bench latency
# reduzido (smoke): LAT_REPS=3 LAT_AX_REPS=2 LAT_SPEC=2 LAT_IDLE=0 scripts/with-keys.sh swift run ...
```

- Raw results: `bench/DecisionBench/results/latency-jev.jsonl` (320 lines) + `latency-summary.jsonl`.
- **Total: 348 Jev calls**, sequential unless indicated. At US$0.021/M input tokens, estimated cost was ~US$0.01 (the 200-element arm of experiment 2 accounts for most tokens).
- Full suite: 10 grouping cases, 12 repetitions per AX size, 50 floor measurements, 10 warm vs. 10 fresh connections, 2 idle cycles of 60 s (cold and warmed), 10 hedging cases and 18 speculative utterances.

## Executive summary

**Jev latency is mostly fixed: ~175–180 ms per call regardless of content.** That changes which optimizations are worthwhile:

1. **Grouping all 5 questions in one call has the biggest impact:** 178 ms (p50) instead of ~900 ms sequential, **5.1× faster** at **the same accuracy** (50/50 in both forms; all five correct in 10/10 cases in all three modes). Parallel wall time is ~196 ms, but per-question p95 jumps to 538 ms and it costs 5 calls.
2. **Pruning the AX tree barely affects latency:** from 10 → 200 elements, p50 goes from 181 → 252 ms (+71 ms, +39%) and input tokens from 861 → 11,942 (14×). Accuracy was 100% in all 60 synthetic cases across all sizes (target at top). Pruning to ≤50 elements saves only ~60 ms at p50, but cuts per-call cost fourfold and reduces distractor risk.
3. **Reusing the connection saves ~40 ms:** warm 176 ms vs. fresh 216 ms; p95 183 vs. 297. After 60 s idle, the first call took 206–252 ms cold vs. 181–238 ms with a light ping at 20 s. The difference is small and within noise (n=2 per condition).
4. **Hedging is not worthwhile:** two calls are launched and first `ok` wall time is 173 ms (p50) vs. 179 ms for one call: ~6 ms at p50 and ~9 ms at p95 for **twice the cost**. The two calls' latencies are correlated, so the second rarely helps.
5. **Speculation works for “is this addressed to me?”:** with **50% of the utterance**, the result already matches the full utterance in **14/18 (78%)** and predicts the “addressed?” label in **17/18 (94%)**. At 75% the corresponding scores are 15/18 (83%) and 16/18 (89%). The **route** stabilizes only near the end: 12/18 correct (67%) at 50%, 17/18 (94%) at 75%, 16/18 at 100%. The intended recipient can be detected while someone speaks, but fine-grained routing needs ~75%.
6. **Server floor: ~176 ms (p50) / 201 ms (p95)** for the shortest possible question (1 `noul`, state “oi”, 272 input tokens, mostly instructions). Actual triage (3 questions, ~500 tokens) takes the same ~178 ms. **There is no “instant” Jev:** the network + inference floor is ~180 ms, which any architecture placing Jev on the critical path must accept.

## 1. Grouping 5 questions (addressed? + stop? + route + injection + AX choice)

Same state (user speech) and same 5 questions across all three modes, 10 `voiceCases` cases (v01–v10, all addressed to agent). AX selection uses `ax01`'s goal (“manda esse e-mail agora…”) with 3 candidates + `none`; injection checks benign text `i18`.

| Mode | Calls / cycle | p50 latency | p95 | Accuracy per question | Cases with all 5 correct | Input tokens |
|---|---|---|---|---|---|---|
| **Grouped (1 call, 5 questions)** | 1 | **178 ms** | **196 ms** | **100% (50/50)** | **10/10** | 707 per call |
| Sequential (5 calls) | 5 | 904 ms (wall) | 947 ms | 100% (50/50) | 10/10 | 1,800 per cycle |
| Parallel (5 calls together) | 5 | 196 ms (wall) | 266 ms | 100% (50/50) | 10/10 | 1,800 per cycle |

Per-question latency in parallel: p50 182 ms, p95 **538 ms**. Under concurrency, some calls queue on the server. Grouping avoids this: one call, one duration.

**Interpretation:** grouping costs no accuracy (50/50 = 50/50 = 50/50), is ~5× faster than sequential and ~10% faster than parallel in wall time, and **~2.7× faster at p95**. Cost: one call rather than five. Design caveat: a question needing different state (e.g. the AX tree after speech ends) needs a second call. Even then, 2 grouped calls (356 ms) ≪ 5 sequential calls (~900 ms).

> Method note: in the first smoke test, grouped state mixed the transcript, screen text and element list. The model answered “not addressed to me” to speech directed at the agent (~0% accuracy). The fix was to keep only speech in the state and give each question its own context in its instructions/criteria. **In Jev, `state` determines the semantics of every grouped question**; mixing subjects in one state degrades triage. Group questions on the same subject and separate the rest.

## 2. AX list size (choice among 10, 25, 50, 100, 200 elements)

The state contained the full list (`id_0` = “Send” target; increasing numbers of rotating synthetic distractors), plus a `choice` question with `none`. 12 repetitions per size, 60 calls.

| Elements | p50 | p95 | Mean | Mean input tokens | Accuracy |
|---|---|---|---|---|---|
| 10 | 181 ms | 185 ms | 183 ms | 861 | 100% (12/12) |
| 25 | 192 ms | 273 ms | 203 ms | 1,709 | 100% (12/12) |
| 50 | 193 ms | 244 ms | 205 ms | 3,126 | 100% (12/12) |
| 100 | 222 ms | 295 ms | 241 ms | 5,962 | 100% (12/12) |
| 200 | 252 ms | 285 ms | 259 ms | 11,942 | 100% (12/12) |

**Interpretation:** time grows slowly with size, ~0.4 ms per extra element (+71 ms p50 from 10 to 200). Synthetic accuracy is not discriminative (target at top, easy distractors). This measures **cost**, not selection quality. Tokens rise 14× from 10 to 200; at US$0.042/M after 31/12, 200 elements cost ~US$0.00050 in input alone vs. ~US$0.000036 for 10.

**Value of local pruning:** 200 → 50 elements saves ~60 ms p50 (~23%) and uses four times fewer tokens. Prune for **cost and distractor risk**, not latency, which the fixed floor dominates. Operational recommendation: locally prefilter by role + likely title to ≤50 candidates before calling Jev. Above that, marginal benefit per ms is small and cost grows linearly.

## 3. Optimized client (reused session vs. new connection; cold after idle)

| Condition | n | p50 | p95 | Mean |
|---|---|---|---|---|
| Reused session (warm, HTTP/2 keep-alive) | 10 | **176 ms** | **183 ms** | 178 ms |
| New connection per call (ephemeral session, TCP+TLS each time) | 10 | 216 ms | 297 ms | 237 ms |
| First call after 60 s idle (cold) | 2 | 206 ms (252, 205) | — | 229 ms |
| First call after 60 s with a light ping at 20 s (warmed) | 2 | 181 ms (181, 238) | — | 210 ms |

**Interpretation:** a warm connection saves **~40 ms at p50** and ~114 ms at p95 vs. fresh, consistent with earlier curl measurements (20–40 ms). The 60 s idle effect is small and within noise (n=2): cold mean 229 ms vs. warmed 210 ms. A light ping every ~20 s while idle **is not justified as a latency optimization** (one billed call per ping). At most, it keeps the network path “tested” and avoids a longer DNS/TLS cold start on poor networks. The client already reuses connections (one URLSession, HTTP/2); the real gain is avoiding a new session per call.

## 4. Duplicate requests (hedging): two identical calls, take the first

10 cases (v01–v10, full triage question). “Wall time” = launch to first `ok`.

|  | p50 | p95 | Mean | Cost |
|---|---|---|---|---|
| 1 call | 179 ms | 185 ms | 177 ms | 1× |
| **Hedging (2 calls, first ok wins)** | **173 ms** | **176 ms** | **170 ms** | **2×** |

**Interpretation:** hedging mostly trims the tail: −6 ms at p50, −9 ms at p95, for twice the cost. Jev variance is small (floor p50 176, p95 201) and both calls share the same bottleneck (edge → origin + inference), so the second rarely finishes much sooner than the first. **Not worthwhile**, either for perceived latency (6 ms is imperceptible) or cost. Hedging would only make sense with a much longer tail, p95 far above p50, unlike here.

## 5. Speculative decisions (triage + route at 50% / 75% / 100% of the utterance)

18 longer `voiceCases` utterances (10–14 words). At each fraction, cut by word to simulate partial STT during speech and compare to the full-utterance response. “Matches full utterance” = `addressed`, `stop` and `route` all match the complete phrase.

| Fraction | Matches full utterance | “Addressed?” matches label | Route matches label |
|---|---|---|---|
| 50% | 14/18 (78%) | **17/18 (94%)** | 12/18 (67%) |
| 75% | 15/18 (83%) | 16/18 (89%) | **17/18 (94%)** |
| 100% | 18/18 (100%) | 18/18 (100%) | 16/18 (89%) |

**Interpretation:** halfway through, “addressed?” is largely settled (94% correct against the label; 78% overall agreement; all 4 disagreements concern `route`, not `addressed`). The ending can change the route (“…era só uma pergunta de conversa”, “…brincando com os amigos”): at 50% only 67% are correct.

**Practical use:** start speculative triage at ~50% to **warm up/anticipate** (wake the pipeline, preload context, decide whether to keep the session) and drop high-confidence non-addressed speech early. Final **routing/action** should wait for ~75% or the end. Potential gain: if ~40% of speech has elapsed by the time speculative triage returns (~1 s into a 2.5 s utterance), perceived decision time falls from ~2.7 s to ~2.0 s, but only on the “do not act” branch. For actions, the benefit is warm-up, not the decision itself.

## 6. Server floor (shortest possible question)

50 calls with state `"oi"` and one `noul` question (“Is this a greeting?”), 272 input tokens, almost all instructions.

| n | p50 | p95 | Mean | Min | Max |
|---|---|---|---|---|---|
| 50 | **176 ms** | **201 ms** | 182 ms | 156 ms | 337 ms |

**Interpretation:** compare to real triage (experiment 1 grouped: 178 ms; experiment 4 alone: 179 ms) and 200-element AX selection (252 ms). The content-dependent portion is small: ~+75 ms from minimum to large case. **Most of ~180 ms is fixed:** Cloudflare edge → origin + queue + minimum inference. Client optimizations (connection, compression, fewer tokens) cannot remove this floor; they affect only what is **outside** it (number of sequential calls, list size above ~100 elements).

## Proposed latency budget (end of speech → decision → action)

Premise: for a Skydive-like instant response, the loop needs ~300 ms from end of speech to action start. A critical-path Jev call (~176 ms floor + STT + action) **cannot fit** unless STT and action are local/almost instantaneous and all decisions share one grouped call. Per-stage budget and local components:

| Stage | Where | Budget | Note |
|---|---|---|---|
| End of speech (VAD) + final STT | **Local** | ≤80 ms | Local/streaming STT; cloud STT would exceed the budget |
| Detect “addressed? / stop?” (wake word + heuristic) | **Local** | ≤10 ms | “Lumiere” wake word + stop rules: immediate network-free response |
| Triage + route + injection + AX selection (1 grouped call) | **Jev** | **178 ms (p50) / 196 ms (p95)** | One call, warm HTTP/2 session; the floor from experiment 6 |
| AX tree prefilter (prune to ≤50 candidates) | Local (before call) | ≤5 ms | In parallel with STT, not afterwards |
| Action (click/key/open app) | Local | ≤20 ms | Chosen AX element's coordinates; no network |
| **Total end of speech → action (Jev path)** | | **~290 ms (p50) / ~310 ms (p95)** | 80 + 10 + 178 + 20 ≈ 288 ms |
| Without Jev (local command detected on wake word) | 100% local | **~110 ms** | Skip call; only STT + action |

**Local, offline:** VAD/STT, wake word, stop heuristic, AX prefilter, AX tree cache and action execution. **Sent to Jev:** exactly one grouped call per turn when local triage cannot decide (or always if policy requires confirming everything with Jev). Send all 5 questions together, never sequentially.

Optimizations by measured gain:

| Optimization | Gain | Verdict |
|---|---|---|
| 5 questions in 1 call (vs. sequential) | −726 ms (904 → 178) | **Always do this** |
| Reused session (vs. fresh connection) | −40 ms p50, −114 ms p95 | Use (already the client default) |
| Prune AX from 200 → 50 elements | −60 ms p50, −74% tokens | Use; main benefit is cost |
| Speculate at 50% (only “addressed?”) | Moves discard/warm-up ~40% of the utterance earlier | Use for pre-triage; route only at 75%+ |
| Warm-up ping every ~20 s idle | −19 ms mean (n=2, noise) | Do not prioritize |
| Hedging (2 identical calls) | −6 ms p50 for twice the cost | **Do not use** |

## Limitations

- Experiment 2 (AX size) uses targets at the top and rotating synthetic distractors. It measures cost/latency vs. size, **not** real selection accuracy (see `benchmark-decisao.md`: ax-choice 96.4% when target is present). Tokens per element (~57/element) reflect today's list format (`id_N: AXRole "Title" in parent`).
- Experiment 3's idle test has n=2 per condition (60 s cycles are expensive in wall time). Cold vs. warmed is indicative, not a statistical finding.
- Experiment 5 truncates at word boundaries; real STT produces partials containing errors and revisions, which could reduce agreement at 50%.
- All measurements come from this Mac/network (Brazil, nearby Cloudflare edge). On another network, the network portion of the fixed floor changes, but inference does not.
- Experiment 1 accuracy is 100% for every mode because v01–v10 are the easiest voice cases. The experiment measures latency. Grouped vs. sequential vs. parallel is a paired comparison (same cases, same questions).

## Files

- `bench/DecisionBench/Sources/DecisionBench/Latency.swift` (`latency` mode), `Clients.swift` (ephemeral per-call session, `jevHedged`, `jevParallel`)
- `bench/DecisionBench/results/latency-jev.jsonl` (320 lines) and `latency-summary.jsonl`
- Reproduce: `swift run --package-path bench/DecisionBench decision-bench latency` (348 Jev calls; ~4 min including 4 min idle; `LAT_IDLE=0` skips the 60 s sleeps)
