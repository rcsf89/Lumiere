# Lumière

Lumière is a Windows desktop assistant you can use without leaving the application you are working in. Open it from the notification area, type a request, and read the answer on screen. Speech input, spoken replies, model providers and access to a window are separate choices.

**R14 is development source, not a production release.** The Windows interface has been exercised in an isolated Windows 11 environment. There is no approved public installer, automatic update feed or bundled production speech-recognition engine.

## Try the interface

1. Open Lumière from its notification-area icon. If you prefer a keyboard shortcut, enable **Ctrl+Shift+Space** in the tray menu. Escape dismisses the invocation; the shortcut does not approve actions.
2. Use **Text only** for written replies or choose text and voice. Dictation is a separate setting; choosing text-only replies does not turn the microphone on.
3. In **Settings**, choose an **Interface theme**. The app remembers your choice. The interface and speech language are selected independently: Portuguese (Portugal), English, Spanish, French, German, Japanese and simplified Chinese are available as interface languages.

### Written replies

A reply looks for a corner of the current monitor that avoids the foreground window, the pointer or caret, and the top status capsule where possible. A maximized window may still be covered.

- **Adaptive background:** the panel is chosen to stand apart from the desktop; the text contrasts with the panel.
- **Text only, no background:** the card disappears. The lettering takes its color from the contrast calculation and has a thin outline for busy backgrounds.
- **Five reading sizes:** choose a smaller or larger size in Settings or from the tray, even when no answer is visible. The preference is saved locally and applies to subsequent text replies. **Normal** uses the R14 reading size, 35% larger than the previous default.
- **Reading controls:** page through long replies, return to the beginning, hold the current answer temporarily or close it. The reading controls do not extend the hard privacy deadline.

Contrast selection samples a small set of colors in the chosen region. It does not need to read the words behind the reply, store a desktop screenshot, or send those color samples to a provider. The Windows high-contrast setting takes precedence.

## Theme gallery — running on the desktop

Nine authentic captures of the corrected invocation bar, with an English draft entered but not submitted. Select a detail image to see the full desktop capture. These are native palettes, not mockups.

| Liquid Glass | Instrument | Origami |
| --- | --- | --- |
| [![Liquid Glass invocation bar](docs/screenshots/runtime-theme-01-detail.png)](docs/screenshots/runtime-theme-01.png) | [![Instrument invocation bar](docs/screenshots/runtime-theme-02-detail.png)](docs/screenshots/runtime-theme-02.png) | [![Origami invocation bar](docs/screenshots/runtime-theme-03-detail.png)](docs/screenshots/runtime-theme-03.png) |

| Hologram | Living Aurora | Vision |
| --- | --- | --- |
| [![Hologram invocation bar](docs/screenshots/runtime-theme-04-detail.png)](docs/screenshots/runtime-theme-04.png) | [![Living Aurora invocation bar](docs/screenshots/runtime-theme-05-detail.png)](docs/screenshots/runtime-theme-05.png) | [![Vision invocation bar](docs/screenshots/runtime-theme-06-detail.png)](docs/screenshots/runtime-theme-06.png) |

| Nucleus | Prism | Void |
| --- | --- | --- |
| [![Nucleus invocation bar](docs/screenshots/runtime-theme-07-detail.png)](docs/screenshots/runtime-theme-07.png) | [![Prism invocation bar](docs/screenshots/runtime-theme-08-detail.png)](docs/screenshots/runtime-theme-08.png) | [![Void invocation bar](docs/screenshots/runtime-theme-09-detail.png)](docs/screenshots/runtime-theme-09.png) |

### Written replies on screen

Actual native interface demonstrations with sample text, not model-generated responses. No microphone or model was used.

| Adaptive panel | Text only |
| --- | --- |
| [![Adaptive response panel](docs/screenshots/runtime-adaptive.png)](docs/screenshots/runtime-adaptive.png) | [![Text-only response](docs/screenshots/runtime-bare.png)](docs/screenshots/runtime-bare.png) |

[Settings screenshots and image provenance](docs/screenshots/README.md).



## What Lumière can do

| Task | Behavior |
| --- | --- |
| Plan before acting | `/plan` previews supported commands without executing them or contacting a model. |
| Find a control | `/guide` points out a uniquely identified accessible control without clicking it. |
| Watch an approved window | `/watch` adds short, scoped visual-change awareness to a request. It is not ambient recording or a continuous desktop video feed. |
| Open an application | Supported launch commands are dispatched once. Lumière checks the identity of the foreground window before reporting a verified result. An uncertain result requires a manual check, not an automatic retry. |
| Use a local language model | Configure an already-running compatible local model server, such as Ollama or LM Studio. Local-only mode does not silently fall back to a cloud provider or install a model. |
| Use speech | Local Windows speech output supports Portuguese (Portugal) when a compatible voice is installed. Azure speech and compatible remote transcription require explicit configuration outside local-only mode. There is no always-listening wake word. |
| Measure a session | `/latency start`, `/latency show` and `/latency stop` expose bounded in-memory counts and timings. These are not recordings of user content or measurements of when pixels became visible. |
| Review or stop work | Sensitive actions use a separate review flow. The Stop control interrupts ongoing work; a voice command or shortcut does not substitute for required approval. |

**On-device dictation is experimental.** Model routing and cancellation have been tested with on-device speech models in an isolated QA build. Selecting a language is not proof that a recognizer is installed or ready. The ordinary build refuses the experimental path without the required reviewed resources. QA-only manifests, recordings, model weights and test binaries are not release assets.

## Build and verification

The Windows app uses Swift with native Win32 and C++ components. Use a disposable Windows x64 environment with Swift for Windows, Visual Studio 2022 C++ tools and a compatible Windows SDK. The build wrapper initializes the compiler and SDK for the current process.

```powershell
.\scripts\build-windows.cmd build --build-system native --build-tests
.\scripts\build-windows.cmd build --build-system native -c release --product LumiereWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
```

The build produces a development executable, not an installer. Building the tests is not the same as running them. For the R14 reply interface, isolated QA included 85 contrast checks, 60 reading-size and layout checks, and native render checks at the smallest, normal and largest settings. These results do not qualify every device, accessibility configuration, voice model or provider.

## Privacy and documentation

Start with [Privacy](PRIVACY.md) and [desktop automation risks](AGENT-RISK.md), particularly before allowing screen access, microphone access or remote processing. A loopback URL alone is not proof that a downstream model service is offline.

- [Windows build and distribution notes](docs/lumiere-distribuicao-windows.md)
- [Local model configuration](docs/lumiere-modelos-locais.md)
- [Speech input and output](docs/lumiere/voz-e-ditado.md)
- [Contributing](CONTRIBUTING.md) and [security reporting](SECURITY.md)

## License

Lumière’s original, separable contributions are licensed under the [MIT License](LICENSE-MIT). The inherited code remains under [Apache License 2.0](LICENSE); third-party libraries, assets and model weights retain their own licenses. For redistribution, preserve the applicable notices and see [Licensing](LICENSING.md), [NOTICE](NOTICE) and [Asset provenance](ASSET-PROVENANCE.md).
