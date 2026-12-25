# Privacy

Lumière is a desktop assistant under development. Its privacy behavior depends on the providers and voice services the user explicitly configures. This document describes the intended behavior documented in the repository; it is not a guarantee that every build, provider, local server, or Windows configuration behaves identically.

## Data Lumière may process

Depending on the features used, Lumière may process:

- typed or dictated requests;
- microphone audio and speech transcripts;
- text selected for speech synthesis;
- screen images and accessibility-tree information from an approved window;
- application and window metadata needed to perform a requested action;
- provider configuration, model identifiers, and API credentials;
- local diagnostic or failure-report data if the user enables it.

Screen and accessibility content can contain highly sensitive information even when the user did not intend to share it. Protected-field masking and window scoping reduce risk but cannot recognize every sensitive item. In particular, accessibility metadata is not OCR and may not identify sensitive text or images presented as ordinary content.

## Remote providers

Lumière supports user-configured remote model and voice providers. When a remote provider is selected and used, the request data needed for that feature is sent to that provider. Depending on configuration, this can include prompts, transcripts, text for speech synthesis, audio for transcription, and screen images for a vision-capable model.

Examples documented in this repository include OpenAI-compatible providers, OpenCode, Azure AI Speech, and OpenAI-compatible transcription endpoints. Each provider has its own terms, retention, region, billing, and privacy practices. Configuring a provider does not by itself prove where that provider processes or retains data.

Remote voice services are intended to be explicit opt-ins. Azure AI Speech, when enabled, receives text for speech synthesis or audio for transcription. Local-only mode is intended to disable remote providers and remote voice rather than silently falling back to them. Local-only mode does not by itself provide local dictation: the normal build includes no approved local speech-to-text engine or weights, so transcription is unavailable in that mode rather than falling back to a remote service. Local Windows text-to-speech is a separate capability and does not imply local speech recognition. Outside local-only mode, explicitly enabling Azure speech synthesis or dictation takes precedence over the local Windows voice or the configured provider's dictation respectively.

## Local models and local-only mode

Local model support is designed around user-installed servers such as Ollama or LM Studio on a loopback address. Local-only mode is intended to prevent remote providers from entering the session or receiving requests if a local model fails.

A loopback address is not proof of end-to-end local processing. The local server, a proxy, a tunnel, system filtering, or the model configuration may forward data elsewhere. Lumière also cannot attest to model weights or to the behavior of other processes. For strong isolation, use already-downloaded models, block outbound network access for both Lumière and the local server, and verify behavior in an isolated Windows environment.

## Credentials

Provider and Azure keys are intended to be stored in the Windows Credential Manager rather than in plain-text configuration or the Git repository. Credential reuse is intended to be bound to the provider identity and HTTPS origin. Disabling a provider may not delete a stored credential; remove it from Windows Credential Manager if deletion is required.

Never paste a real key into an issue, pull request, screenshot, log, or failure report. Anyone who controls the Windows account or the running process may be able to compromise credentials or data.

## Diagnostics and failure reports

The failure-report flow is designed to be local. Local error recording starts disabled and requires explicit acceptance. The report is shown to the user and can be copied or saved as a file; the current design has no report server, configurable report endpoint, report token, or automatic sending. If the user manually shares a copied or saved report, its contents become the user's responsibility to review and redact.

Diagnostics may still contain application/provider identifiers, timing, counts, error types, or other metadata. Review any file before sharing it.

The explicitly enabled `Lumiere.debug.logTranscripts` diagnostic is separate from the failure-report flow. It may keep recognized speech and request text in local application or operating-system logs. Recognized credentials are masked before the diagnostic sink, but unrelated private text and unrecognized secrets can remain. Keep this option disabled when testing real accounts; use synthetic messages, and review existing logs before sharing them.

Provider configuration and operating-system credential-store data are not project source. Never include machine-specific configuration, private certificates, diagnostic dumps, or backups in a commit, issue, pull request, or uploaded build.

## Telemetry

No Lumière telemetry service or automatic failure-report upload is part of the current documented design. That does not mean the application never uses the network: user-selected providers, voice services, downloads, updates, model servers, and operating-system or third-party components may communicate over the network according to their configuration.

## User controls and limits

Users should:

- prefer local-only mode when remote processing is not acceptable;
- enable remote voice or vision only when needed;
- avoid using Lumière with password managers, banking, private communications, or other sensitive windows unless the risk is understood;
- review provider settings, regions, billing controls, and retention terms;
- remove stored credentials that are no longer needed;
- review diagnostics and failure reports before sharing them.

Lumière is under development and has no approved final public distribution. Privacy behavior must be rechecked for the exact build and configuration being used.
