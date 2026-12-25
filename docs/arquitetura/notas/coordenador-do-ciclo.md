# Real-time loop coordinator

`Sources/LumiereRuntime/Loop/`. The overall loop design is in [`ciclo.md`](../ciclo.md); this note covers the concurrency and safety decisions in `SessionCoordinator`.

## Components and ports

- `SessionCoordinator` (actor): publishes the `idle`, `listening`, `thinking`, `acting`, `awaitingConfirmation`, `interrupted`, and `error` states on `EventBus` and `Overlay`.
- `LoopPorts.swift`: `TurnRouter`, `StepGate`, `StepExecutor`, `Observer`/`DetailedObserver`, and `VoiceIO`.
- `LoopTimingBus`: per-stage timings (`trigger`, `firstPartial`, `routeDecided`, `firstPlannerLine`, `gateEvaluated`, `actionStarted`, `turnFinished`, etc.) from `ContinuousClock`. The `detail` field carries structural labels only, never user text.
- Default limits per turn: 12 steps and 90 s.

Every step follows the same path: validate the action and `@eN` references → `StepGate` → confirm or block if necessary → serial execution → journal (`ActionJournal`) → fresh observation.

## Concurrency

- **One turn at a time.** Before opening another turn (including when the user speaks over the reply), cancel the previous one and wait for it. Two input actions never run in parallel.
- **Monotonic state.** `state` and `stateSequence` change before any `await`; a delayed `overlay.show` cannot overwrite newer state.
- **Turn generation.** After a suspension point, every effect rechecks cancellation, the active generation, and expiry. Opening another listening window increments the generation so an expired turn cannot stop the next listening session.
- **A double interruption publishes only one `.interrupted`.** The marker (`lastInterruptedGeneration`) is written in the same synchronous section that changes the generation.
- **A deadline independent of child cooperation.** The turn body races the deadline in unstructured tasks. The loser is abandoned, not awaited (`Task.value` ignores cancellation and a `TaskGroup` would wait for a stuck child). The final state and notice are published first. Stopping observation and speaking the notice run detached, with a 100 ms limit and a token preventing a delayed notice from being spoken in the next turn.
- **Single use.** After `stop()`, `start()` refuses to run and records `startError`.

## Planning and replanning

- After an action invalidates elements, the coordinator requests `continuePlanner` with the new snapshot and history.
- Continuation calls are bounded. Two consecutive responses with no executable action end the turn (`nothing-done`). Without this, empty responses generated 277,826 calls in roughly 700 ms in one test.

## Confirmation and interruption

- The voice channel is installed before publishing the confirmation request. Overlay, voice, and timeout race; the first cancels the others.
- Stop words take precedence. Voice energy during confirmation only quiets the assistant; the transcript decides.
- Only short yes/no phrases count as answers. A “sim” rejected by policy (high risk, physical confirmation required) neither approves nor opens a new turn. A compound phrase declines the pending action and starts a new turn; the refusal is journaled first.
- Synthetic input events (own marker, non-HID source, or own process PID) do not count as user actions.
- There is one input tap; it stops only when the last subscriber across all streams leaves.

## Per-step safety

- **Freshness fails closed.** A step with `@eN` and no provenance, or with an unknown generation (`0`) in the step or observation, is rejected: equality without a generation does not establish that the identifier was not recycled.
- **One observation context.** Snapshot, image, geometry, metadata, and generation come from the same capture, read before any suspension.
- **Point-based actions** hit-test before the gate. For a drag, the more restrictive endpoint wins (secure field first, then the app's own UI).
- Untargeted typing and keystrokes resolve the focused element before the gate.
- A speculative route is reused only when the normalized final text matches the partial exactly. “apaga” is not equivalent to “apaga tudo”.
