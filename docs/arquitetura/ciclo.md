# Real-time loop: Phase 2 design

**Date:** 19/12/2026 · **Status:** implemented; updated through 21/12/2026

## Goals

The loop brings the modules together into an agent that listens, decides and acts while the user speaks. The user can interrupt at any time.

| Path | From end of speech to first action | When |
|---|---|---|
| Local (FastPath) | ~110 ms, no network | Instant command with a single target |
| Decision (Jev, one batch per turn) | ~290 ms | Choosing between targets, ambiguity, yes/no |
| Planner (streaming generator) | First action as soon as the first canonical line is complete | Open-ended goal, multiple steps, text to compose |
| Stop | ≤ 10 ms to cancellation; ≤ 50 ms for the overlay to show "interrompido" | Voice ("para"), Esc×2, user mouse/keyboard input |

Figures come from `docs/pesquisa/latencia-jev.md` and `docs/arquitetura/fastpath.md`.

## 1. Components and locations

Everything that composes platform protocols lives in the portable `LumiereRuntime` target (`contratos.md` §2).

| Component | Path | Role |
|---|---|---|
| Planner | `Runtime/Planner/` | Compact prompt and streaming parser for canonical lines (`planner.md`) |
| Router | `Runtime/Routing/` | Combines FastPath, Decision and Planner in a `RouteDecision`; speculates on interim transcripts |
| Session coordinator | `Runtime/Loop/` | State machine, `Task` tree, interruption, observe → act loop |
| Voice pipeline | `Runtime/Voice/` | STT session, end-of-speech detection (endpointing), spoken interruption (barge-in), spoken responses (TTS) |
| Observer | `Runtime/Observation/` | AX snapshot and frame, prefetching, diff after each action, invalidation of `@eN` |
| Safety gate in the loop | `Runtime/Loop/` (call) + `Core/Safety/` (rule) | Every action passes through the gate; confirmation goes to the overlay and voice |
| App composition | `LumiereApp/` | Wires up concrete Mac components, global shortcut, settings and onboarding |
| End-to-end latency | `bench/LoopLatency/` | Measures each stage using timing events on the `EventBus` |

## 2. Anatomy of a turn

1. **Activation.** Via the global shortcut, the word "Lumiere" with the microphone open (open session, `fastpath.md` §1.2), or text.
   - The coordinator switches to `listening`. The overlay animates the droplet out of the notch.
   - **Parallel warm-up:**
     - the observer takes an AX snapshot and enables capture at the active frame rate;
     - the decision provider's `warmUp()` is called;
     - the generator connection becomes ready.
   - None of this blocks listening.
2. **Interim transcript.** The router receives each partial transcript and runs FastPath on it. The aim is to speculate, never execute:
   - at ~50% of the utterance, ask "é comigo?" (is it addressed to me?), which was correct in 17/18 research cases;
   - at ~75%, predict the route. For Decision, prepare the batch of questions; for Planner, prepare the prompt.
   - A speculative action **never** runs before the final transcript.
   - **Decision (19/12/2026):** the fraction of the utterance is not measured. While the user is speaking, there is no way to know how much remains, and estimating it by comparing partial and final transcripts is unreliable. The "50%" and "75%" figures describe router heuristics for each partial (uncertain route → ask "é comigo?"; likely route → prepare). The voice pipeline does not emit a fraction. The router's `utteranceFraction` remains optional for tests and benchmarks; no producer currently sets it. Reuse still requires the final text to match exactly (RT3b).
   - **Planner draft (21/12/2026):** when the recognizer marks a pause (`Transcript.endsSegment`), the planner starts responding. Without that marker there is no draft, even if the words stop changing. There are at most 2 drafts per utterance across all clauses run while the shortcut is held (`RoutingContext.speech`). For shortcut input, a partial is read in the same way as the final: only noise ("hum", "ok") is excluded. This also applies on the Decision route, in parallel with Jev.
     - **Shortcut pill:** it has its own microphone, so it notifies the session when it opens (`beginPanelSpeech`) or is dismissed (`cancelPanelSpeech`). Opening it starts reading the screen without waiting. Model connections open on shortcut press (`PressedRouter`), once per press; without a key, none opens.
     - **The final transcript wins:** it always uses the entire audio recording. The text at the pause never replaces it: a quiet "não" can pass for silence. No draft step is issued before the final. A clause that runs while the shortcut is held (`runClauseTurn`) makes its own plan.
     - **What waits for release:** closing tabs, windows or apps, quitting and deleting never run at a pause (`LiveSpeechCoordinator`), so "fecha a aba… não, cancela" does not close anything.
     - **When a draft can be reused:** same words, history, app, window, dialogs and page (`DraftScreen`). The page is the same if its address, when present, has not changed and all the original text outside lists is still there. Self-updating values ("0:42", "há 2 min", "40%") are not compared. When in doubt, discard. The image is not compared. Different punctuation between words also discards a draft, except at the end of the request and after the wake word (`SpokenWords`).
     - **When a draft cannot be reused in full:** retry a call that failed before the final transcript. A refusal ("Não dá"), question or unparseable line about a screen that has changed does not end the turn. Dictated text must match the final transcript, or the step is cut (`DictatedText`).
     - **Each step** is retargeted to the foreground screen (`PlannerRoundPolicy.draftCarriedOver`) or cut, in which case the app replans. A repeated button is checked against its own row's text (`TargetIdentity`); a unique button or a key also requires the list text to remain. A key or text with no target requires the planned focus until a draft step deliberately changes focus. The step then passes through the safety gate like any other.
     - **Never start a draft** with a password manager in the foreground or a secure field in focus.
     - **Logging:** `speculation started`, `reused saved-ms=…`, `discarded reason=…`, `cut answer`, `cut text` and `skipped reason=…`, without the user's words.
3. **End of speech.** The voice pipeline detects the end (SpeechAnalyzer endpointing plus silence) and delivers the final `Transcript`. The router decides:
   - **local:** FastPath provides the steps;
   - **decision:** one batched `DecisionRequest` (its `state` defines the meaning of all questions); the answer becomes steps;
   - **planner:** `StreamingPlanParser` emits a `PlannedStep` as each line completes;
   - **ignore:** nothing happens; the session returns to `idle` or stays open.
4. **Each step**, in order:
   1. Validate with `Action.validate()`; every `@eN` must exist in the current snapshot.
   2. `SafetyGate` chooses between three outcomes:
      - **allow:** proceed;
      - **confirm:** enter `awaitingConfirmation`; the pill shows a redacted summary and the voice asks. The answer comes from a physical click (on the panel) or speech ("confirmar"/"cancelar"; the gate specifies whether the word suffices or the name or shortcut is required: `VoiceApproval`, `SpokenApproval`). For a shortcut request, the microphone opens only for that answer and closes with the prompt; for a typed request, it does not open. A timeout counts as "não";
      - **block:** speak a short reason and end the turn.
   3. `ActionExecutor` executes the action (`acting`). The overlay highlights the target and shows the ghost cursor.
   4. `ActionJournal` records it.
   5. The observer takes another snapshot and, if the step changes the screen, a frame diff. Previous `@eN` references become invalid.
5. **Planner loop.** For multistep tasks, the planner repeats observe → act:
   - using the new snapshot and short history until `done`, `ask "…"` (which becomes a spoken question and reopens listening), or the limit;
   - the default limit is 12 steps and 90 s per turn. On reaching it, the agent speaks and stops.
6. **Response.** A short spoken sentence at the end, or when there is something to say. It respects silent mode, which stays on until the user chooses otherwise, and stops immediately if the user speaks.

## 3. Concurrency and interruption

- The coordinator is an `actor`. Each turn has **one** root `Task` with structured children: routing, generation, execution and speech.
- **Interrupting means cancelling the root.** Interruption can come from:
  - Esc×2 (detector active throughout the session);
  - the user's mouse or keyboard (non-synthetic events);
  - voice;
  - the UI;
  - `SafetyGate`.
- The executor, generator and speech already support cooperative cancellation. Critical cleanup, such as mouseUp, runs outside cancellation.
- A new utterance addressed to the agent during an active turn cancels the previous turn (barge-in), **except** "sim"/"não" while a confirmation is pending.
- After an interruption:
  - show `interrupted` for ~1.5 s, then `idle`;
  - the journal keeps the complete record;
  - "desfaz" on the next turn uses the journal's undo strategies.
- **Two input actions never run simultaneously.** Execution is serial; only observation and network activity run in parallel.
- **Stopping speech (decision, 19/12/2026):**
  - `VoicePipeline.stop()` ends everything: listening, STT **and** current speech (cancels TTS and stops playback).
  - `stopSpeaking()` stops only speech; listening continues (the barge-in path).
  - Cancelling the caller's `Task` for `speak()` stops playback. Speech is structured work, not a detached `Task`.
  - On all these paths, `speechFinished` is emitted **exactly once** for each started utterance, even when interrupted.
  - Speech stops quickly: the ≤10 ms Stop target applies to playback.
- **STT finalization (decision, 19/12/2026):** the STT session guarantees that `finishInput()` returns only after emitting the final transcript or closing the stream without a final transcript. `VoicePipeline` uses no fixed delay: it awaits `finishInput()` and drains the stream before declaring the utterance over.
- **Turn generation (decision, 19/12/2026):**
  - Before applying any effect after an `await` (speech, state publication, or changes to observation, token or turn), check that the turn generation is still active. Otherwise discard the effect.
  - Opening listening (`beginListening()`) starts a new generation.
- **Single-use coordinator (decision, 19/12/2026):**
  - After `stop()`, `SessionCoordinator` cannot be used again. Each session creates a new coordinator (`SessionAssembly.makeSession`).
  - Calling `start()` after `stop()` is rejected and records `SessionCoordinatorStartError.alreadyStopped` in `startError`. It does not throw, to preserve the signature used by `AppComposition`.
  - If restarting the same instance is ever needed, this rejection must become a logged, thrown error.

## 4. States

`idle → listening → thinking → acting ⇄ awaitingConfirmation → idle`

Any state can lead to `interrupted` or `error`. The coordinator publishes `stateChanged` on the `EventBus`; the overlay and menu bar icon just reflect that state.

## 5. Observability and latency

- Each stage publishes an event with a monotonic timestamp:
  - activation;
  - first partial;
  - speculation;
  - end of speech;
  - route selected;
  - first planner line;
  - gate;
  - action start and end;
  - new snapshot.
- `bench/LoopLatency` replays turns using recorded audio and test apps and measures p50/p95 for “end of speech → start of first action” on each path.
- Logs pass through the `Redactor`. No user text reaches disk beyond what the journal already allows.

## 6. Outside Phase 2

- MCP, Standard/Fast modes and OSWorld-style evaluation: Phase 3.
- Native tool calling in generators: only if the canonical-line planner shows a real limitation.
