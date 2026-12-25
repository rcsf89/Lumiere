# End-to-end loop latency (`bench/LoopLatency`)

Measurement of **“end of speech → start of first action”** (`docs/arquitetura/ciclo.md` §5) using the actual `SessionCoordinator`, `TurnRouterEngine`, `FastPathEngine` and **live Jev `jev-1.16.0` provider** (`LUMIERE_LIVE=1`; key read from `~/.config/lumiere/keys.env`, never printed or written to the repository).

- **Date:** 19/12/2026 (development Mac, debug build, `--jobs 2`).
- **Package:** `bench/LoopLatency/` (40 turns in `turns.jsonl`: 12 `local`, 10 `decision`, 10 `planner`, 8 `ignore`).
- **Raw data (outside the repository):** `loop-latency-*.jsonl` and `loop-latency-summary-{fake,live}.json`.
- **Fakes in this measurement:** voice (scripted transcripts without audio endpoint detection), observer (static snapshot, no AX/SCKit capture cost), gate (always `.allow`) and executor (configurable 5 ms per step). The fake generator delivers one plan line every 80 ms.

## Targets vs. measurements (end of speech → `actionStarted`)

| Path | Target (`ciclo.md` §5) | Fake coordinator (`p50` / `p95`) | Live Jev coordinator (`p50` / `p95`) | Live Jev direct API (`p50` / `p95`) | Assessment |
|---|---:|---:|---:|---:|---|
| **Local** (`FastPath`) | ~110 ms | 1.19 / 2.33 ms (spec)<br>1.82 / 2.12 ms (nospec) | 0.41 / 0.46 ms (spec)<br>0.37 / 0.47 ms (nospec) | 0.31 / 0.46 ms (spec)<br>0.08 / 0.14 ms (nospec) | ~109 ms left for voice/endpointing and the real executor |
| **Decision** (single Jev batch) | ~290 ms | 219.5 / 223.3 ms (spec)<br>218.4 / 237.2 ms (nospec) | 245.7 / 272.4 ms (spec)<br>244.3 / 288.2 ms (nospec) | 250.6 / 294.6 ms (spec)<br>240.9 / 270.8 ms (nospec) | Below target even with fallback to the 80 ms fake planner (no image) |
| **Planner** (first line) | First line | 85.7 / 88.4 ms (spec)<br>89.1 / 91.3 ms (nospec) | 83.7 / 87.6 ms (spec)<br>88.0 / 90.3 ms (nospec) | 84.5 / 89.8 ms (spec)<br>81.9 / 87.8 ms (nospec) | Coordinator overhead before action: **0.3–1.5 ms** after the first line |
| **Ignore** | No action | `route_p50` 0.64 ms | `route_p50` 0.11 ms | `route_p50` 0.09 ms | No perceptible cost |

> **About `decision` in this run:** the harness used `screenImage: nil`. A `local_command` without a located box does **not** become `.local([])`; it goes to the planner. Thus live Jev's `route_p50` was **152.1–154.5 ms** (`p95` **186.8–202.3 ms**), and `action_p50` (**244.3–245.7 ms**) already includes the ~85–90 ms to the fake planner's first line.

## Timing by stage (real coordinator, `live` Jev, `n = 40` per arm)

| Stage (`LoopTimingStage`) | `local` (`p50`) | `decision` (`p50` / `p95`) | `planner` (`p50`) |
|---|---:|---:|---:|
| `routeDecided` (end of speech → route) | 0.12–0.13 ms | **152.1–154.5 / 186.8–202.3 ms** | 0.21–0.24 ms |
| `firstPlannerLine` (end of speech → first line) | — | 254.5–262.5 ms *(no-image fallback)* | **83.4–87.7 ms** *(80 ms fake generator)* |
| `actionStarted` (end of speech → first action) | **0.37–0.41 ms** | **244.3–245.7 / 272.4–288.2 ms** | **83.7–88.0 ms** |
| Internal overhead (`route` → `action`) | ~0.25–0.28 ms | ~0.3–1.5 ms *(in addition to the planner)* | ~0.3–1.5 ms |

With `fake` mode configured as `decisionMs = 120`, `generatorMs = 80`, `executorMs = 5`, `reps = 2` (320 rows in total), combined `SessionCoordinator` + `BenchGate` + `BenchObserver` overhead ranged from **0.3 ms** (live) to **1.3 ms** (fake). The variation is debug-build scheduling noise.

## Speculation (50% / 75%): on vs. off

| Layer | Arms | `reused_speculation` | Local `p50` | Decision `route_p50` | Planner `action_p50` |
|---|---|---:|---:|---:|---:|
| Coordinator (`TurnRouter` port) | `fake-spec` vs. `fake-nospec` | **0 / 80** | 1.19 vs. 1.82 ms | 129.6 vs. 126.6 ms | 85.7 vs. 89.1 ms |
| Coordinator (`TurnRouter` port) | `live-spec` vs. `live-nospec` | **0 / 40** | 0.41 vs. 0.37 ms | 152.1 vs. 154.5 ms | 83.7 vs. 88.0 ms |
| Direct API (`TurnRouterEngine`) | `direct-fake-spec` vs. `direct-fake-nospec` | **50 / 80 (62.5%)** | 0.09 vs. 0.08 ms | 214.9 vs. 212.3 ms | 83.8 vs. 85.0 ms |
| Direct API (`TurnRouterEngine`) | `direct-live-spec` vs. `direct-live-nospec` | **25 / 40 (62.5%)** | 0.31 vs. 0.08 ms | 250.6 vs. 240.9 ms | 84.5 vs. 81.9 ms |

### What the data show about reuse and open sessions

1. **Reuse at the port:** `TurnRouterEngine` reused speculation for **62.5%** of turns (25/40 `live`, 50/80 `fake`: all compatible partials for `local`, `decision` and `planner`). Reuse at the measured port (`TurnRouter.speculate -> Void`) was **0%**: it discards `PreparedRoute`. Local CPU savings (`PlannerPromptBuilder` + `DecisionBatchBuilder`) are small (~1–2 ms in fake mode). A substantial gain will only come if speculation **starts the network request (Jev) or warm-up before speech ends**, potentially saving ~150 ms on the decision path.
2. **`sessionOpen` at the port:** the 40 turns include follow-up commands without a wake word (`abre o Safari`, `fecha a aba`, `clica no enviar`, `acha o botão de enviar`, `organiza minha caixa de entrada`). At the measured port (`sessionOpen = false` fixed), these became `ignore`:
   - `local`: **8/12** executed via the port vs. **12/12** via the direct API (the other 4 are 2 follow-ups without a wake word and 2 stops recorded as `none` by the collector).
   - `decision`: **7/10** planned + **1/10** local via the port vs. **8/10** + **2/10** via the direct API (the 2 without a wake word became `ignore`).
   - `planner`: **7/10** via the port vs. **8/10** via the direct API.

## Where the time goes

1. **Local path:** almost the entire ~110 ms budget is available for the components that are still fake: voice endpointing and actual execution via AX/CGEvent. Routing + coordinator takes **<2 ms**.
2. **Decision path:** **~98% of time to `routeDecided`** is the HTTPS call to Jev (**152 ms `p50`**, **187–202 ms `p95`**). With a real `screenImage` for `target_box`, expect the upload/vision cost measured in 1b (~400–600 ms with a 300×300 image; see `latencia-jev.md`).
3. **Planner path:** **>98% of time to `actionStarted`** is the generator's TTFT (time to first token/line). The router and coordinator add **<2 ms**.

## Recommendations from the measurement

1. **Carry `sessionOpen` and the prepared speculation through the port** (`LoopPorts.swift`). Implemented after this measurement: `RoutingContext.sessionOpen` and `speculate` returning `PreparedRoute?`.
2. **Start the speculative network call at ~75% of the utterance** (target saving: ~100–150 ms on decisions); cancel if the final text diverges.
3. **Keep the router's 600 ms budget:** Jev's text `p95` was 202 ms; a stalled network call is abandoned at 600 ms in favor of the planner.
4. **Remeasure with real voice and observer components**, a real `screenImage` in the `decision` arm and a streaming generator.

## Reproduction

```sh
swift build --package-path bench/LoopLatency --scratch-path ~/.lumiere-build/loop-latency --jobs 2
LAT_REPS=2 ~/.lumiere-build/loop-latency/debug/loop-latency fake
LUMIERE_LIVE=1 LAT_REPS=1 scripts/with-keys.sh ~/.lumiere-build/loop-latency/debug/loop-latency live
```
