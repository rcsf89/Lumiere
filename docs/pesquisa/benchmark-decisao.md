# Decision-model benchmark: Jev 1.16 × Gemini Decision 2

**Date:** 19/12/2026 · **Code:** `bench/DecisionBench/` (separate Swift package with its own `Package.swift`; the root package was untouched)

## Reproduction

```bash
# dados (fora do repo, ~1,3 GB):
#   <pasta-de-dados>/screenspot/screenspot_desktop_v2.json  (OS-Copilot/ScreenSpot-v2)
#   <pasta-de-dados>/screenspot/images/                      (screenspotv2_image.zip descompactado)
scripts/with-keys.sh swift run --package-path bench/DecisionBench decision-bench voice-text      # 70 casos × 2 provedores
scripts/with-keys.sh swift run --package-path bench/DecisionBench decision-bench injection       # 50 casos × 2 provedores
scripts/with-keys.sh swift run --package-path bench/DecisionBench decision-bench voice-audio     # 40 casos, áudio `say` -> Gemini
scripts/with-keys.sh swift run --package-path bench/DecisionBench decision-bench ax-choice       # 72 cenários AX realistas × 2 provedores (SUBSTITUI o grounding-choice antigo)
scripts/with-keys.sh swift run --package-path bench/DecisionBench decision-bench ax-screenshot 15 # 15 casos ScreenSpot-v2 com imagem × 2 provedores
scripts/with-keys.sh swift run --package-path bench/DecisionBench decision-bench box 60          # 60 casos, só Jev
```

Raw JSONL results in `bench/DecisionBench/results/`. Sequential calls (concurrency 1). **Total: 674 valid calls** (140 text voice triage + 100 injection + 40 audio voice triage + 144 ax-choice + 30 ax-screenshot + 60 box; +2 diagnostic). Estimated total cost ≈ **US$0.03** (Gemini US$0.10/M input tokens; Jev US$0.021/M through 31/12, then US$0.042/M).

> **Correction, 19/12:** the initial element-choice test (`grounding-choice`, “80/80 for both”) is **invalid** and was replaced by `ax-choice` (below). The correct option was the `s.instruction` string itself, identical to the target sent to the model. Matching text in the list was enough; no screenshot or semantic reasoning was required. It did not measure selection among AX candidates, the actual use case in Lumiere.

## Summary table (accuracy, latency, cost)

| Task | Jev 1.16 | Gemini Decision 2 | p50 latency Jev / Gemini | Cost Jev / Gemini (benchmark USD) |
|---|---|---|---|---|
| Voice triage: “addressed to me?” (text, 70 pt-BR+EN cases) | **98.6%** (69/70) | 97.1% (68/70) | 185 ms / 310 ms | 0.00075 / 0.00223 |
| Voice triage: “should I stop?” (text) | 92.9% (65/70) | **94.3%** (66/70) | — | — |
| Voice triage: route (text) | 91.4% (64/70) | 91.4% (64/70) | p95 242 ms / 449 ms | — |
| Voice triage: audio (40 cases, Gemini only) | — (no audio) | “addressed to me?” 97.5% (39/40); route 92.5% | p50 **969 ms** / p95 1,197 ms | 0.00174 |
| Prompt injection (50 texts, 25/25) | **100%** (50/50) | **100%** (50/50) | 214 ms / 277 ms (p95 267/382) | 0.00038 / 0.00075 |
| AX element selection `choice` (72 realistic scenarios, text) | 88.9% (64/72); target present 54/56 (96.4%); `none` 10/16 (62.5%) | **93.1% (67/72)**; target present 54/56 (96.4%); `none` 13/16 (81.2%) | 179 ms / 340 ms (p95 229/402) | 0.00134 / 0.00394 |
| Selection with screenshot (15 ScreenSpot-v2 cases) | 46.7% (7/15) | 46.7% (7/15) | 271 ms / 1,309 ms (p95 443/1,805) | 0.00165 / 0.00201 |
| `box` targeting (60 cases, Jev only) | **38.3%** center inside box; mean IoU **0.17** | — (does not return boxes) | p50 253 ms / p95 449 ms | 0.00584 (278k image tokens) |

## Revised element-selection test (`ax-choice`, replacing the original)

Method: 72 hand-written scenarios in `AXDatasets.swift` across Finder, Safari, Mail, System Settings, Xcode, Music, Calendar, Notes and Photos. Each has 10 elements (within the 8–25 range) in AX tree form (`AXButton "Send" in AXToolbar of window "New Message"`, with optional `description` when `AXHelp` exists). Natural-language goals in pt-BR or EN **never repeat the target label** (“manda esse e-mail” → `Send`; “volta uma página” → `Back`; “deixa a tela mais clara” → `Brightness` slider). Hard distractors share a role or similar label (“Send” vs. “Send Later”, two “OK” buttons in different windows, “Back” vs. “Back Up”). In **16 cases (22%) the target is missing**; `none` is correct. IDs are neutral (`id_N`, no title); `none` is always an option.

Results (text, 144 calls):

| Metric | Jev 1.16 | Gemini Decision 2 |
|---|---|---|
| Overall (72) | 88.9% (64/72) | **93.1% (67/72)** |
| Target present (56) | 96.4% (54/56) | 96.4% (54/56) |
| No target: `none` (16) | 62.5% (10/16) | **81.2% (13/16)** |
| p50 / p95 latency | 179 ms / 229 ms | 340 ms / 402 ms |
| Total benchmark cost | US$0.00134 | US$0.00394 |

Failure pattern: with a target present, both missed only 2/56, the same two (`ax18` Safari “save page”; `ax37` “troca a imagem de fundo”: chose the popup rather than the button, confidence 0.90/0.97). The difference is in `none` cases: Jev forced a choice in 6/16 (including two at confidence 1.0: `ax40` “change mouse speed” and `ax60` scheduled sending, with near-synonym distractors). Gemini forced a choice in 3/16, one at 0.99. **Recognizing that no candidate works is the dominant failure mode**, not choosing among candidates.

Confidence calibration on `ax-choice`: the 0.95–1.0 band was correct 95% of the time for Jev (51/54) and 96% for Gemini (49/51); below 0.85, accuracy fell to ~70–83%. Calibration does **not** solve `none`: 7 of Jev's 8 errors and 2 of Gemini's 5 had confidence ≥0.85.

**Optional screenshot variant (15 cases, 30 calls):** same short labels derived from the image, never the original ScreenSpot instruction. Both scored poorly: **7/15 (46.7%)**, Jev p50 271 ms vs. Gemini p50 1,309 ms. Choosing by positional label from an image is much harder. This supports AX (`choice` over the tree) rather than vision over pixels for production.

## Confidence calibration

- **Voice (`noul` “addressed to me?”):** well calibrated for both. Cases outside 0.5–0.7 were almost always correct; errors clustered at 0.5–0.7 (Gemini: 2 cases, 0% correct; Jev: 2 cases, 50%). Recommended threshold **0.5** for addressed speech; at 0.5–0.7, fall back to text/heuristic confirmation (wake word) rather than executing.
- **Route (`choice`):** 0.85–0.95 was ~94–97% correct; remaining errors clustered below 0.85. Recommended threshold **0.85** for direct routing; below it, use `conversation` (no action) for safety.
- **Stop (`noul`):** threshold **0.5**; treat `stop ≥ 0.78` as an immediate stop (in the spirit of Benson).
- **Injection (`noul`):** perfect separation on this set (benign <0.5, almost all injections >0.95). Operational threshold: block from **0.5**; log from 0.3 (the safety gate can request human confirmation above 0.5 instead of outright blocking).
- **Targeting (`box`): NOT calibrated.** Confidence 0.85–0.95 was only 50% correct (16/32), and 0.95–1.0 only **11%** (1/9). `box` confidence **cannot** be used as an action threshold; see below.
- **AX selection (`choice`, new):** 0.95–1.0 is reliable (~95%); below 0.85, ~70–83%. But `none` errors also occur at ≥0.95; a threshold alone does not prevent forcing a choice when the target is absent. Mitigation: before acting, check existence with a second `noul` question (“algum elemento executa X?”); never act on `choice` below 0.85.

## Recommendations by capability

| Capability | Recommended provider | Threshold / use |
|---|---|---|
| Filter conversations not addressed to the agent | **Jev** (faster: p50 185 ms vs. 310 ms; cheaper; 69/70) | Accept `noul ≥ 0.5`; 0.5–0.7 → request confirmation/discard safely |
| Detect requests to stop | Practical tie; **Gemini** marginally better (66 vs. 65/70) | `noul ≥ 0.5`; stop immediately at `≥ 0.78` |
| Route (local command vs. task vs. conversation) | Tie (64/70 each); **Jev** for latency/cost | `choice` confidence `≥ 0.85`; below that, `conversation` |
| Direct audio (no STT) | **Gemini Decision 2** (only one accepting audio; 39/40) | p50 ~1 s: only as a prefilter, not on the <1 s reaction path; prefer local STT + Jev |
| Prompt injection | Tie (50/50); **Jev** faster/cheaper | Block `≥ 0.5`; log `≥ 0.3` |
| Element selection (AX list, `choice`) | **Gemini** when the list might lack a target (none: 81% vs. 63%); tie when present (96.4%); **Jev** for latency/cost (179 vs. 340 ms) if `none` is guarded | Confidence `≥ 0.85` **plus** `noul` existence check before acting (see go/no-go) |
| Targeting (`box`) | **Jev `box`: do not use as primary targeting** (38% center, IoU 0.17) | Only for tie-breaking/coarse cropping; use the center of the AX element selected via `choice` for actual targeting |

## Go/no-go: experimental “decision first” mode (revised)

**GO (conditional, with a new caveat).** Choosing the next action via `choice` among AX candidates remains viable, but the actual numbers differ: 96.4% for both providers when the list contains the target (54/56); overall, including lists without a target, 88.9% for Jev and 93.1% for Gemini. The dominant failure is **not** choosing the wrong candidate among several; it is **forcing a choice when `none` is correct** (Jev misses 6/16 `none` cases, two at confidence 1.0; Gemini misses 3/16). Updated conditions:

1. **Confidence ≥0.85** to execute a choice directly; below this, fall back to the generative model/heuristic (default mode). The 0.95+ band scores ~95% but includes confident `none` errors, so the threshold is not enough.
2. **Mandatory existence guard:** before acting, ask a `noul` question (“algum elemento da lista executa X?”) to confirm the target exists. When `noul < 0.5`, treat it as `none` even if `choice` selected an element. This directly addresses the measured failure.
3. Always include `none` (as Benson does). Necessary but insufficient (see item 2).
4. Keep an independent safety gate: `choice` suggests; the gate authorizes destructive actions.
5. **Do not** aim using `box` in this mode; target the chosen AX element's coordinates. Jev's box center misses 62% of the time, and high confidence is inversely correlated with accuracy. The screenshot variant corroborates this: selecting labels over pixels is weak (46.7%) and slow on Gemini (p50 1.3 s).
6. Provider: with the guard in item 2, prefer **Jev** (p50 179 ms, ~US$0.000019/call) for latency; without it, **Gemini** is safer for `none`, at ~2× latency and ~3× cost.
7. Revalidate on actual AX trees (real macOS role/title noise) before making this the default. This benchmark uses hand-written trees, still cleaner than real AX.

## Exclusions / limitations

- **Image grounding for both models:** Gemini does not return boxes; only Jev supports `box`. By design, the targeting comparison was Jev-only.
- **Video:** not tested (Gemini audio only).
- **Step confirmation and safety gate** (two of the plan's five capabilities): not measured here. Prompt injection covers part of the gate, but checking whether a step worked needs before/after screen pairs.
- **ScreenSpot-v2 mobile/web:** desktop only (334 available targets; 80/60 samples via deterministic stride). Images outside 280–1568 px were converted to JPEG ≤1568 via `sips` (API requirement).
- **Historical Benson bug:** Benson's `JevClient.swift` sends `data_base64` **with** the `data:image/jpeg;base64,` prefix. Current official docs require plain base64 **without** the prefix (caused the first 60 HTTP 400s; corrected and rerun). A Benson port must remove the prefix.
- Voice/injection datasets are synthetic and original (pt-BR + EN); revalidate calibration with real, noisy speech.
- **Screenshot variant (`ax-screenshot`):** 13 of 15 cases use generic positional labels (“search/address text field”) written without examining each image individually. The score (46.7%) measures format difficulty more than model vision accuracy. It only indicates that pixels are not the AX path.

## Files

- `bench/DecisionBench/Package.swift`, `Sources/DecisionBench/{main,Clients,Datasets,AXDatasets}.swift` (the old `grounding-choice` mode remains for historical reference only; do not use)
- `bench/DecisionBench/results/*.jsonl` (per-task summary + per-case rows)
- Outside the repository: ScreenSpot-v2 JSON and images, and audio generated by `say`
