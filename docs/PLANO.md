# Lumiere: goal, decisions, architecture, and phases

## Goal

An open-source, real-time computer-use agent. The user speaks or types; it sees the screen, acts, and can be interrupted at any time. macOS comes first, with Windows and Linux to follow.

## Decisions

- **Language:** Swift 6 with a portable core and platform adapters.
- **License:** Apache 2.0.
- **BYOK:** users bring their own keys and choose their models. Nothing is tied to one project configuration.
- **Decision models:** interpret requests, filter out conversation not addressed to the agent, detect prompt injection, select screen elements, and confirm steps. Without a decision provider, only local commands work.
- **Capability-based routing:** each provider declares its capabilities (`noul`, `choice`, `score`, `box`, audio or image input, text generation, speech). The app uses what is configured.
- **Safety outside the model:** each step passes through the local SafetyGate code. See [`seguranca/politica-safetygate.md`](seguranca/politica-safetygate.md).
- **Keyless transcription:** Apple Speech (`SpeechAnalyzer`) on macOS 26 or newer, or local Parakeet Ultra on Apple Silicon. An API with the user's own key is also supported.
- **Planner without tool calling:** the text model writes canonical lines, one action per line, and each can execute as soon as the line is complete.

## Architecture (SwiftPM targets)

| Target | Portable? | Contents |
|---|---|---|
| `LumiereCore` | Yes | Model, events, model-free local layer (FastPath), action journal and undo, safety policy |
| `LumiereProviders` | Yes | Contracts and connectors for decisions, text generation, speech to text, and text to speech |
| `LumierePlatform` | Yes (protocols only) | Screen, accessibility, input, audio, overlay, secrets, and hardware profile |
| `LumiereRuntime` | Yes | Router, planner, agent loop, observation, execution, voice, configuration, and onboarding |
| `LumiereTestSupport` | Yes | Protocol fakes used in tests |
| `LumiereMac` | No | ScreenCaptureKit, AX, CGEvent, audio, Parakeet, Keychain, and AppKit |
| `LumiereApp` | No | Menu bar app |
| `lumiere-mcp` | Yes | MCP server (Phase 3; currently a placeholder) |

Portable targets never import Apple frameworks. `scripts/check-portable.sh` checks this, and CI also builds and tests those targets on Linux.

## Phases

| Phase | Deliverable | Status on 19/12/2026 |
|---|---|---|
| 0, foundation | Repository, CI, studies, and first benchmarks | Complete |
| 1, contracts and modules | Types, protocols, fakes, and implementations for each area | Complete |
| 2, real-time loop | Listen, decide, act, verify, and interrupt | Integrated into `main`; macOS and Linux CI passing |
| 3 | MCP, Standard and Fast modes, and evaluation with OSWorld-style tasks | Planned |

Windows and Linux follow as new `LumierePlatform` adapters. See the [platform survey](pesquisa/plataformas.md).

## Future

Ideas recorded on 19/12/2026; no action required now.

- **Lumiere Cloud:** a hosted service billed monthly, available as another configured provider. It would offer better decision models (candidates: Gemini Decision 2 and GLiDE v1.3, both scoring 79 in the Artificial Analysis ranking) and leading transcription (candidates on 19/12/2026: MAI-Transcribe-2.5, Scribe v3, Fun-Realtime-ASR; open weights: SOV-Transcribe-1), without requiring the user's own key. The app remains open (Apache 2.0); the service backend can be proprietary and closed. Use a contributor license agreement (CLA) with outside contributors.
- **Conversation mode (speech to speech):** the user talks and Lumiere responds aloud, like ChatGPT or Gemini voice mode (candidates: Gemini Live, Phonic 1.1, Gemini 4 Live). Mac control stays with the decision model; speech to speech handles conversation and spoken responses.
- Before choosing any speech model, test it in pt-BR: the ranking has no Portuguese data.

## Further reading

- Design: [`contratos.md`](arquitetura/contratos.md), [`ciclo.md`](arquitetura/ciclo.md), [`fastpath.md`](arquitetura/fastpath.md), [`planner.md`](arquitetura/planner.md).
- Safety: [`modelo-de-ameacas.md`](seguranca/modelo-de-ameacas.md).
- Measurements: [`pesquisa/`](pesquisa/).

## Working on the code

- Build outside the repository: `swift build --scratch-path ~/.lumiere-build/<pacote>` (likewise for `swift test` and `swift run`). Spikes and benchmarks are separate packages in `spikes/<nome>/` and `bench/<nome>/`.
- Keys live only in `~/.config/lumiere/keys.env`, outside the repository (template: [`keys.env.exemplo`](keys.env.exemplo)). Load them per command with `scripts/with-keys.sh <comando...>`.
- Do not add screenshots, audio recordings, or other personal data to the repository.
