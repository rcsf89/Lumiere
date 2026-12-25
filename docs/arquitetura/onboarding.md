# Onboarding logic (portable)

**Target:** `LumiereRuntime/Onboarding/` · **Date:** 19/12/2026

This document describes the portable state machine (`OnboardingFlow`), Soto-style speech recommendations (`SpeechRecommendation`), the string catalog (`OnboardingStrings`, in `pt-BR` and `en`) and progress persistence (`OnboardingStateStore`). The screen only reads descriptors and dispatches actions.

## 1. Step sequence (`OnboardingStep`)

| Order | Step | Optional? | Completion criterion |
|---|---|---|---|
| 1 | `welcome` | No | The user acknowledges the explanation of the app and its safety model (Esc×2, voice, mouse, and confirmation for risky actions). |
| 2 | `permissions` | No | Minimum permissions granted: `accessibility`, `screenRecording` and `inputMonitoring`. The app recommends `microphone` and `speechRecognition` but does not require them for text-only use. |
| 3 | `voice` | Yes | The user selects an available STT engine (`appleSpeech` or `cloudBYOK`) or skips this for now. |
| 4 | `providers` | Yes* | A decision key is present (Jev 1.16 by default) **or** the user explicitly enables local mode (`fastPathOnlyMode`). Text generators are optional. |
| 5 | `shortcutAndDemo` | No | The global shortcut is not empty and the safe demo has completed (e.g. `"abre a Calculadora"` / `"open Calculator"`). |
| 6 | `completed` | — | Final state. |

\* The user must have a decision key **or** choose local-only FastPath mode (skipping `providers` automatically sets `fastPathOnlyMode = true`).

## 2. Permissions and panel names by macOS version

Rules:

- **Never grants permission by itself:** `refreshPermissions()` only queries `PermissionsProvider.status(_:)`. `openSystemSettings(for:)` runs only when the user explicitly clicks `"Abrir Ajustes"` / `"Open Settings"`.
- **Recheck on return to the foreground:** the app should call `refreshPermissions()` whenever it regains focus (`didBecomeActive`).
- **OS-specific wording (`OnboardingStrings.permissionPanelName`):**

| macOS version | Name in `pt-BR` | Name in `en` | Affected services |
|---|---|---|---|
| **27.3+** | **Ignorar Proteção do Sistema e dos Apps** | **System & App Protection Override** | Accessibility, Screen Recording and Input Monitoring |
| **27.0 – 27.2.x** | **Controle de Dispositivo e Acesso a Dados** | **Device Control and Data Access** | Accessibility |
| **≤ 26** | **Acessibilidade** | **Accessibility** | Accessibility |

For Microphone and Speech Recognition, the panel name remains the permission name on all versions.

## 3. Soto-style speech recommendations (`SpeechRecommendation`)

`SpeechRecommendation.recommend(for:locale:)` takes `HardwareInfo` (via `HardwareProfileProvider`) and applies a deterministic offline rule.

Availability:

- **`appleSpeech`:** macOS 26+ (`SpeechAnalyzer`); no API key, server or download.
- **`parakeetLocal`:** Apple Silicon with a Neural Engine and at least 7.5 GiB of RAM (8 GB Macs). The model must be downloaded and verified before selection.
- **`cloudBYOK`:** a user-supplied key for an OpenAI-compatible API.

Recommendation order:

1. Apple Silicon with a Neural Engine and at least 16 GiB of RAM: local Parakeet.
2. Otherwise, on macOS 26+: Apple Speech.
3. Otherwise, if the hardware supports Parakeet: local Parakeet.
4. Otherwise: cloud with the user's own key.

## 4. Providers, keys and "Testar conexão" (Test connection)

- The `providers` step defaults to `Jev 1.16` for decisions (`provider.jev.apiKey`) and allows optional generators.
- `saveAPIKey(_:for:isDecisionProvider:)` writes the key **directly to the `SecretStore`**; never to `providers.json` or `onboarding.json`.
- `saveProvidersConfiguration(_:)` delegates to `ConfigurationStore` (validation + atomic `0600` write).
- `testConnection(configuration:)` assembles `ProviderRegistry` through `ProviderFactory` and calls the injectable `OnboardingConnectionTester`. The default tester is 100% offline: it checks for a ready decision provider or generator in the registry and otherwise reports the first issue (`missingSecret`, `missingFactory`, etc.). No network call occurs during tests.

## 5. Persistence and resume (`OnboardingStateStore`)

- Default file: `~/Library/Application Support/Lumiere/onboarding.json` on macOS; on Linux, `$XDG_CONFIG_HOME/lumiere/onboarding.json` or `~/.config/lumiere/onboarding.json` (injectable in tests; resolved by `PortableStorageDirectory`, shared with configuration).
- Versioned (`"version": 1`; unknown versions throw `LumiereError.unsupported`).
- Atomic write with mode `0600` (parent directory created with `0700`).
- The state contains no secrets: only the current step, completed/skipped steps, language, permission states, selected speech engine, `fastPathOnlyMode`, `configuredDecisionKeyPresent`, global shortcut and last connection-test result.
- To resume on app launch, call `try await flow.restoreIfPresent()`.

## 6. Strings (`OnboardingStrings`)

A concise catalog in `pt-BR` and `en`, without unnecessary technical terms. It covers titles, descriptions, button labels, one-sentence reasons for permissions, panel names by macOS version, speech badges and the demo command (`"abre a Calculadora"` / `"open Calculator"`).
