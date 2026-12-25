# Provider configuration (BYOK)

**Target:** `LumiereRuntime/Configuration/` · **Date:** 19/12/2026

This document describes the persisted model, validation rules and factory that assemble the `ProviderRegistry` (see `docs/arquitetura/contratos.md` §5 and `docs/arquitetura/ciclo.md`) from the user's choices without writing plaintext keys to disk.

## 1. Overview

```
providers.json (0600, no keys)
       │
       ▼
ConfigurationStore ──► ConfigurationValidator (schema v1, URLs, models, credential scan)
       │
       ▼
ProvidersConfiguration
       │
       ├──► SecretStore (Keychain in the app; EnvironmentSecretStore / InMemorySecretStore)
       ├──► HTTPTransport (URLSessionTransport; fakes in tests)
       └──► PlatformProviderFactories (Apple Speech, Jev, Gemini Decision)
       │
       ▼
ProviderFactory.build(...) ──► ProviderBuildResult { registry, registeredIDs, skippedDisabledIDs, issues }
```

## 2. The `providers.json` file (`ProvidersConfiguration`)

- Default app path: `~/Library/Application Support/Lumiere/providers.json` on macOS; on Linux, `$XDG_CONFIG_HOME/lumiere/providers.json` (if `XDG_CONFIG_HOME` is a nonempty absolute path) or `~/.config/lumiere/providers.json` (`ConfigurationStore.defaultURL`, via `PortableStorageDirectory`). Tests inject a temporary directory.
- Versioned schema with `"version": 1` (`ProvidersConfiguration.currentVersion`). Unknown versions are rejected on decode with `LumiereError.unsupported`, without crashing.
- Each entry (`ConfiguredProvider`) contains:
  - `id`: stable `ProviderID`;
  - `type`: `jev`, `geminiDecision`, `openAICompatible`, `gemini`, `anthropic`, `openAISpeech`, `apple`, `chatGPTSubscription` or `claudeCodeSubscription`;
  - optional `displayName`;
  - `capabilities`: a set of `Capability` values;
  - `priority`: integer (higher priority wins when the `ProviderRegistry` routes requests);
  - `enabled`: Boolean (defaults to `true` if omitted from hand-written JSON);
  - `baseURL`: optional `URL`;
  - `model`: model name (never empty);
  - `secretRef`: optional `SecretRef`; **only the reference name in the `SecretStore`, never the key**;
  - `limits`: optional `ProviderLimits` (`maxQuestions`, `contextTokens`, `maxOutputTokens`, `timeoutSeconds`);
  - `options`: a nonsecret `[String: String]` dictionary (e.g. `httpReferer`, `xTitle`, `apiVersion`, `voice`, `responseFormat`, `sampleRate`, `locales`).

### Built-in presets

| Preset | `id` | `type` | Default model | `secretRef` | Priority |
|---|---|---|---|---|---|
| `ConfiguredProvider.jev()` | `jev` | `jev` | `jev-1.16.0` | `provider.jev.apiKey` | 100 |
| `ConfiguredProvider.geminiDecision()` | `gemini-decision` | `geminiDecision` | `gemini-decision-2` | `provider.gemini.apiKey` | 80 |
| `ConfiguredProvider.anthropic()` | `anthropic` | `anthropic` | `claude-haiku-5-5` | `provider.anthropic.apiKey` | 95 |
| `ConfiguredProvider.openAI()` | `openai` | `openAICompatible` | `gpt-6-luna` | `provider.openai.apiKey` | 90 |
| `ConfiguredProvider.gemini()` | `gemini` | `gemini` | `gemini-3.5-flash-lite` (verified on 19/12/2026; `gemini-2.5-flash` retired for new users, 404 `NOT_FOUND`) | `provider.gemini.apiKey` | 85 |
| `ConfiguredProvider.openRouter()` | `openrouter` | `openAICompatible` | `anthropic/claude-haiku-5.5` | `provider.openrouter.apiKey` | 80 |
| `ConfiguredProvider.ollama()` | `ollama` | `openAICompatible` | `qwen2.5:7b` | `nil` (local) | 40 (disabled) |
| `ConfiguredProvider.lmStudio()` | `lmstudio` | `openAICompatible` | `local-model` | `nil` (local) | 30 (disabled) |
| `ConfiguredProvider.appleSpeech()` | `apple-speech` | `apple` | `apple-speech` | `nil` (on device) | 100 |
| `ConfiguredProvider.openAISpeechToText()` | `openai-stt` | `openAISpeech` | `whisper-1` | `provider.openai.apiKey` | 50 (disabled) |
| `ConfiguredProvider.openAITextToSpeech()` | `openai-tts` | `openAISpeech` | `tts-1` | `provider.openai.apiKey` | 50 (disabled) |

In addition to the defaults, the Add Provider screen offers:

| Preset | `id` | `type` | Default model | `secretRef` | Priority |
|---|---|---|---|---|---|
| `ConfiguredProvider.quebraGalho()` | `quebragalho` | `openAICompatible` | `muse-ember-1.1` | `provider.quebragalho.apiKey` | 85 |
| `ConfiguredProvider.quebraGalhoDecision()` | `quebragalho-decision` | `jev` | `jev-1.14` | `provider.quebragalho.apiKey` | last resort |
| `ConfiguredProvider.openCodeDecision()` | `opencode-decision` | `jev` | `jev-1.16` | `provider.opencode.apiKey` | last resort |
| `ConfiguredProvider.openCode()` | `opencode` | `anthropic` or `openAICompatible`, depending on the model | `claude-haiku-5-5` | `provider.opencode.apiKey` | last resort |
| `ConfiguredProvider.quebraGalhoAnthropic()` | `quebragalho-anthropic` | `anthropic` | `muse-ember-1.1` | `provider.quebragalho-anthropic.apiKey` | 84 |

OpenCode and QuebraGalho use a single key for decisions and writing (`SharedKeyService`): two entries, one per group, sharing a `secretRef`. An entry reuses a stored key only if the host matches. The model list shows only models suited to the group, based on the capabilities the API declares for each model (`ProviderModelInfo.serves`). For an OpenCode text model it also selects the format (`messages` or `chat-completions`).

The same OpenCode key can draw on the API balance or a Go subscription (`OpenCodePlan`). The entry's address determines which is used: the Go address contains `/inference/go/`. The app queries Go usage with the key; a 200 response means Go, any other response means API balance. The app requests the model list with the key because Go returns only the models enabled for that account. The key test runs a decision on the free `jev-1.13-free` model. Text requests carry `x-opencode-session`, a fresh UUID on each app launch. "Usar outra chave" gives new entries their own `secretRef` and leaves the existing one untouched.

`ProvidersConfiguration.defaults` includes Jev 1.16 (default decision provider), Gemini Decision 2, Anthropic, OpenAI, Gemini, OpenRouter, Ollama, LM Studio and Apple Speech.

## 3. Validation and security rules (`ConfigurationValidator`)

When reading (`load` / `decode`) and before writing (`save`):

1. **No plaintext keys in the file:** a raw JSON scan rejects forbidden field names (`apiKey`, `api_key`, `secret`, `token`, `access_token`, `password`, `authorization`, `bearer`, `privateKey`, etc.) and credential-like values (`sk-…`, `AIza…`, `ghp_…`, `Bearer …`, JWTs, a `PRIVATE KEY` block, an `api_key=…` query). The error identifies only the JSON path and never echoes the suspicious value.
2. **URL policy:** only `https` is allowed, except `http` on `localhost` or `127.0.0.1` for `openAICompatible` (Ollama and LM Studio). Embedded credentials (`user:pass@`), a `query` or a `fragment` in `baseURL` are rejected.
3. **Model:** must not be empty or whitespace-only. For `gemini`, after removing an optional `models/` prefix, it must be a single valid URL path segment (no `..`, `/`, `\`, `?`, `#` or whitespace).
4. **Limits and duplicates:** supplied `limits` must be positive and finite; duplicate `(effectiveKind, id)` pairs are rejected.

## 4. Atomic persistence (`ConfigurationStore`)

- Creates a missing parent directory with mode `0700`.
- Writes JSON to a sibling temporary file created with `0600`, explicitly reapplies `0600` to guard against `umask`, then atomically replaces the destination with `rename(2)` in the same directory (`SecureFileStorage.renameAtomically`; failure throws `LumiereError.system(operation:code:)` with `errno`, with no non-atomic fallback). Reapplies `0600` afterward. Checks directory/file ownership against the effective UID (`geteuid()`), not the username.
- `loadIfPresent()` returns `nil` when the file does not exist yet (useful during onboarding).

## 5. Building the registry (`ProviderFactory`)

`ProviderFactory` takes a `SecretStore`, an `HTTPTransport` and `PlatformProviderFactories` (factories injected by the app for `jev`, `geminiDecision`, `appleSpeech` and `appleTextToSpeech`).

- `openAICompatible`, `gemini`, `anthropic` and `openAISpeech` (STT and TTS) are instantiated directly using `LumiereProviders` connectors.
- `chatGPTSubscription` uses the “Sign in with ChatGPT” session; `claudeCodeSubscription` uses the user's installed Claude Code only after the user accepts the risk notice. Neither stores a key in the file.
- `jev`, `geminiDecision` and `apple` use the closures injected into `PlatformProviderFactories` to keep `LumiereRuntime` portable and independent of macOS-specific frameworks.
- **Graceful degradation:** disabled entries go into `skippedDisabledIDs`. Entries missing a key (`missingSecret`) or factory (`missingFactory`), invalid entries (`invalidConfiguration`), `SecretStore` errors (`secretStoreError`) and initialization failures (`initializationFailed`) are excluded from the registry and reported in `issues` without aborting other providers.
- Error messages in `ProviderBuildIssue` pass through `Redactor`, are truncated to 300 characters and have any known literal key value removed.

## 6. How the app uses it

1. Load with `try ConfigurationStore().loadIfPresent() ?? .defaults`.
2. Instantiate `ProviderFactory(secretStore: keychain, transport: transport, platformFactories: ...)`.
3. Call `let result = await factory.build(configuration: config)`.
4. Pass `result.registry` to the agent loop and display `result.issues` in Settings (e.g. a button to supply a missing `jev` or `anthropic` key).

## 7. Schema evolution

To migrate from `version: 1` to `version: 2`, add an explicit converter in `ProvidersConfiguration.init(from:)` before validation.
