# Lumière: nine Windows interface themes (R14)

This note describes the nine theme definitions added to the Windows source after R13. Each changes the palette of the same interface; the nine options are not nine different application layouts.

## Selecting a theme

Open **Settings → Interface theme**. The selector applies the chosen palette without a restart and stores its index in `HKCU\Software\Lumiere\Appearance\UiTheme`. Supported values are 0–8 in the order below. An invalid value falls back to Liquid Glass. The selector and theme names follow the active interface language. The seven available languages are Portuguese (Portugal), English, Spanish, French, German, Japanese and simplified Chinese.

| Theme | Background | Text | Text/background | Secondary/background | Focus/background | Minimum surface opacity |
| --- | --- | --- | --- | --- | --- | --- |
| C · Liquid Glass | #1B2433 | #F2F6FB | 14.37:1 | 10.14:1 | 9.98:1 | 78% |
| D · Instrument | #18181A | #F5F0E6 | 15.61:1 | 10.64:1 | 11.26:1 | 100% |
| E · Origami | #FAF6EE | #2B2620 | 13.91:1 | 7.81:1 | 7.79:1 | 100% |
| F · Hologram | #0A1222 | #E8F6FF | 16.98:1 | 10.79:1 | 12.91:1 | 82% |
| G · Living Aurora | #141E2E | #F4F8FF | 15.71:1 | 11.09:1 | 12.25:1 | 80% |
| H · Vision | #F5F5F7 | #1D1D1F | 15.46:1 | 8.34:1 | 5.27:1 | 86% |
| I · Nucleus | #0D0F1A | #F2F4FF | 17.41:1 | 11.07:1 | 10.84:1 | 88% |
| J · Prism | #F3F1FA | #242038 | 14.02:1 | 7.90:1 | 7.91:1 | 88% |
| K · Void | #050507 | #FAFAF8 | 19.49:1 | 12.25:1 | 16.30:1 | 92% |

These are fixture calculations for the specified color pairs, not measurements of arbitrary desktop backgrounds or a claim of accessibility conformance for the complete application. The specification keeps risk confirmations opaque (#7F1D1D and #FFF7ED, 9.44:1), without decorative motion or hue rotation. It defines a three-pixel focus ring with a two- to three-pixel offset, reduced-motion handling, and Windows system colors in high-contrast mode.

## Design review and scope

- Prism: hue rotation is specified only for decoration. The text surface stays fixed and at least 88% opaque. Reduced motion should freeze the decoration.
- Void: the proposal calls for a veil or shadow over the desktop (`BlurMode::veilShadow`, minimum opacity 92%).
- The selector is a native, keyboard-focusable control (`WS_TABSTOP`). A permission request uses the separate native review window.
- At design review, Instrument, Origami and Vision could proceed without conditions. The other six had outstanding conditions. A style declaration does not establish that its motion, focus ring, blur or shadow has been wired into every native renderer.
- The Win32 GDI/GDI+ path is not a DWM Acrylic backdrop. The glass palettes use composited opacity. The Nucleus glow and Living Aurora gradient are decorative design elements, not a basis for a text-contrast claim.
- The related speech-policy fixture names Sherpa-ONNX as the proposed local runtime, routes Parakeet V3 to PT/EN/ES/FR/DE and the earlier Cohere Transcribe 2 Nano candidate to JA/ZH, and rejects invalid model/language combinations. Whisper is a separate legacy candidate. These rules and historical selector labels do not activate any engine in a production build.

## Original validation

`Tests/Fixtures/r14_themes_fixture.cpp` reported 211 checks covering nine themes, primary and secondary contrast (at least 4.5:1), focus contrast (at least 3:1), opacity, fallback from an invalid stored choice, reduced-motion and high-contrast policy, the speech routing matrix, and names in seven languages. The portable runner reported 14/14 fixtures. The original theme-design run did not perform a Windows build, visual inspection or DPI validation. Later screenshots must identify the actual Windows build captured; they are not proofs of untested animations or accessibility behavior.
