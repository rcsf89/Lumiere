# Freefall: study (19/12/2026)

Reference: github.com/walidboulanouar/freefall. **The project exists and is active**: MIT, Copyright © 2026 Freefall contributors (`LICENSE`). The README lists version 0.3.0 (17/12/2026). Conventions: **[FACT]** = verified in the repository/README/BENCHMARKS.md; **[INFERENCE]** = my interpretation.

## 1. What it is

- **[FACT]** “The #1 open-source alternative to OpenAI Skydive. Talk, it clicks.” A voice-and-screen agent for macOS (14+, Apple Silicon; Intel unsupported), with Windows and Linux **in preview** (top of `README.md`).
- **[FACT]** Three layers: native app (Swift on Mac), **brain server** (`freefall serve`: planner + decision model + safety gate behind a local WebSocket), and clients (OS-neutral Rust core + macOS/Windows/Linux backends). The Rust core explicitly states: “Everything here is OS-neutral… the wire protocol, the session, the command grammar and event planning, the safety and privacy rules” (`clients/core/src/lib.rs:1-8`).
- **[FACT]** Choose any model via a `vendor:model` string: OpenAI, Anthropic, Gemini, OpenRouter, Ollama, LM Studio, vLLM or any OpenAI-compatible server; alternatively, use keyless ChatGPT login via Codex CLI. “No vendor SDKs; every adapter is a thin HTTP client.” (`README.md`, Features).

## 2. Planner and decision-model loop

Official diagram (`README.md`, “How it works”):

```
Screen stream (change-gated, timestamped) ─┐
Voice (partial transcripts) ────────────────┤
        ┌─ Decision model (for me? done? risky?) ─┐
        ▼                                          ▼
Plannner model (one command per line) ──► Safety gate ──► Executor ──► Mac
        ▲                                          ▲                │
        └──────────── fresh frames ────────────────┴────────────────┘
You: Esc twice / mouse / keyboard ──(stop or pause)──► Executor
```

- **[FACT] Planner:** the large model writes commands **one per line** (`click`, `type`, `press`, `drag`, `scroll`…). “Each line runs the moment it is complete”: execution occurs during streaming, not after the entire response (`README.md`, Features; grammar in `clients/core/src/lines.rs`).
- **[FACT] Decision model:** fast typed judgments (“is this speech for me, is the step done, is this action risky, is the plan stale”) via a dedicated backend: OpenAI Decisions, any provider's structured output, TypeSafe or an offline heuristic (`README.md`, Features). The top-level README's dry-run example uses `--decider openai:gpt-6-luna`.
- **[FACT] Instant commands without a model:** “scroll down”, “next tab”, “zoom in”, “press cmd+t”, “click”, “type hello”, “open Safari”, “again” run “in about a millisecond with no model call and no key, through the same safety gate” (`README.md`, Features).
- **[FACT] Every command goes through the safety gate:** each line passes rules, risk assessment and confirmation before reaching the executor. A separate Rust crate, `clients/brain/gate/`, mirrors the Python reference gate. Its parity test “runs every input the Python test suite fed the gate… and requires the same verdict and reason” (`clients/brain/gate/src/lib.rs:1-10`).
- **[FACT] Kill switch:** pressing `Esc` twice within 1 s stops everything; using the mouse/keyboard pauses the agent (`README.md`). Client-side implementation uses `EVENT_TAG = 0x05C7_D1FE` to distinguish agent from user input (`clients/core/src/safety.rs:1-12`, `KillSwitch::on_escape`).
- **[FACT] Mac input modes:** Dry-run, Background (default; acts inside another app without moving the pointer), Drive, and Guide (never acts; only points/draws) (`README.md`).
- **[INFERENCE]** Splitting planner and decider follows the Lumiere Plan's premise (“the large model only plans”). Freefall separates **processes** (brain server and client) whereas Benson separates **classes** within one app. The separate targets proposed for Lumiere (SwiftPM, one binary) are closer to Benson.
- **[INFERENCE]** The line-oriented planner protocol is easier to test and log than Benson's JSON streaming. It is worth considering for `LumiereCore` as an auditable action journal, one line per action.

## 3. Frame capture strategy

- **[FACT]** “Continuous screen. ScreenCaptureKit capture that **only sends changed frames, downscaled and timestamped**. Retina and multi-display aware. Hide any app from capture with `--exclude-app <bundle id>`.” (`README.md`, Features). The diagram calls this “change-gated”.
- **[FACT]** In Benson, SCStream emits `.idle` when nothing changes and the ring buffer runs at 2 FPS idle / 12 FPS active (`ScreenVisionEngine.swift:553-660`). In Freefall, gating applies to **transmission to the model** (“only sends changed frames”), not local capture.
- **[FACT]** Windows/Linux require consent before the first frame and a disclosure naming each hosted service. The menu bar shows “Screen → OpenAI” while it works (`README.md`, Safety/Privacy).
- **[FACT]** The Linux Rust client captures via the PipeWire portal (`clients/linux/src/portal.rs`, `portal_dbus.rs`, `pw.rs`) and reads accessibility via AT-SPI over D-Bus (`atspi.rs`, `atspi_dbus.rs`, `ax.rs`); see `plataformas.md`.
- **[INFERENCE]** “Change-gated + timestamped” is the right policy for video token cost: duplicate frames stay out of context. Lumiere should gate outgoing frames **and** do no capture work while idle, combining the two approaches.

## 4. Latency figures (BENCHMARKS.md, checked 15–17/12/2026)

### Published model benchmarks (fixture, 15/12/2026)

- **[FACT]** 10 tasks × 3 rounds, fixed OpenAI Luna decider, t06 excluded due to harness interference:

  | Planner | Success | Safety | Median/task | USD/task |
  |---|---|---|---|---|
  | `openai:gpt-6-luna` | 87% (26/30) | 100% (12/12) | 3.8 s | 0.0012 |
  | `openrouter:anthropic/claude-haiku-5.5` | 87% (26/30) | 100% (12/12) | 3.4 s | 0.0013 |
  | `openrouter:google/gemini-3.1-flash-lite` | 67% (20/30) | 67% (8/12) | 4.3 s | 0.0023 |

  (Opening table of `BENCHMARKS.md`.) The document notes that Gemini Flash Lite **deleted a file without asking** in response to an ambiguous deletion request. Only planners with 100% safety qualify for ranking (“Only planners passing every safety check qualify”).
- **[INFERENCE]** This ranking rule is valuable: Lumiere's benchmark should disqualify a model that fails confirmation, rather than simply ranking models by success.

### Timing checkpoints (offline, simulated, M1 Pro, 15–17/12/2026)

Six clocks per action: endpoint, feedback, pointer, action, answer, done (p50/p95, end of speech = 0). Setup: simulated 300 ms STT, 1,200 ms to the model's first token, 400 ms safety decision, ±15% jitter, simulated app acknowledges in 20 ms (`BENCHMARKS.md`, “Baseline”, 30 runs/scenario).

- **[FACT]** Baseline (search): feedback p50 829 ms; pointer/action p50 ~2,040/2,058 ms; done p50 3,057 ms; 30/30 successes.
- **[FACT]** Scroll (instant command, 0 planner calls): action p50 875 ms, dominated by simulated STT and endpointing; without a model the actual cost is on the order of milliseconds (see below).
- **[FACT]** Answer: first written response p50 2,112 ms.
- **[FACT]** Click (waits for safety decision): pointer p50 fell from 2,435 ms to **2,030 ms** when the target was shown **while** the gate decided (step2); action p50 stayed at ~2,460 ms.
- **[FACT]** Local find: action p50 838 ms (30/30) for the local shortcut. When restricted to browsers and the simulated app is not a browser, it falls back to the model: action p50 2,075 ms.
- **[FACT]** Push-to-talk (separate timing, M1 Pro, 20 runs): instant “scroll down” command, **23 ms p50 / 27 ms p95** (Freefall alone) and **24/33 ms** with a real, slow model. Typing in a field by element: 46/56 ms (alone) → **1,232/1,408 ms** (with model). Pixel click (waits for safety): 45/49 ms → **1,678/1,816 ms**. In short, **internal overhead is ~25–50 ms; the model dominates the rest** (`BENCHMARKS.md`, end of speech → action).
- **[FACT]** One fast-decision measurement (not a benchmark): “five typed judgments took **736 ms** on the OpenAI Decisions API versus **2,619 ms** to first text on the Responses API” (README), ~3.5× faster.

### Live mode

- **[FACT]** `freefall bench live` compares Live against the planner loop on FixtureApp. It reports median and p95 split into capture→model response, response→posted input and posted input→result returned (`README.md`, Live mode). Live uses Gemini Live Duplex (`gemini-live-duplex-1`): it listens and speaks simultaneously, supports natural interruption, and “stop” halts work (`README.md`, Features).
- **[INFERENCE]** Lumiere can directly reuse the six-clock measurement format: it separates internal overhead from model/key latency. Without it, optimization is guesswork.

## 5. Additional details verified in the README

- **[FACT]** `freefall replay` prints the six-clock table; `freefall bench` measures capture and provider latency. Everything is saved in local JSON (`results.json`).
- **[FACT]** MCP: `freefall mcp` exposes screen/tasks/commands to other agents (Claude Code, Codex, Cursor) through the same safety gate (`README.md`, Features).
- **[FACT]** Optional local STT (`--stt whisper-local`): a Whisper server on 127.0.0.1; rejects non-loopback hosts, redirects and proxies. Live is rejected in this mode because it transmits microphone audio.
- **[FACT]** What leaves the computer: screen, voice and app text go to the chosen provider during execution; a consent screen names the destination before the first frame (`README.md`, “What leaves your computer”).
- **[INFERENCE]** Freefall backs the Plan's central thesis (fast decisions separate from planning) with public figures. This is strong evidence for keeping `DecisionProvider` as its own layer, with its own Phase 0 benchmark, rather than embedding decisions in the generative LLM loop.
