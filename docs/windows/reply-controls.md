# Windows reply controls (R14)

Use the notification-area icon to open Lumière and its settings. The reply controls below affect **written output**. They do not change the Windows text scale, turn on microphone access, enable a model provider, or approve an action.

## Make answers easier to read

1. Open **Settings** from the Lumière icon.
2. In the speech and behavior section, choose **Text size for this answer**. The five choices, smallest first, are **Very small**, **Small**, **Normal**, **Larger**, and **Much larger**.
3. Choose a size. It takes effect without a separate Save action and becomes the size for subsequent answers. Choose **Normal** to get back to the R14 default.
4. You can also use the size submenu in the tray while no answer is visible. During an active reply, the extra reading controls apply only to that particular reply.

| Size | At 100% Windows scaling |
| --- | ---: |
| Very small | 15.00 device-independent pixels |
| Small | 17.50 device-independent pixels |
| Normal | 20.25 device-independent pixels |
| Larger | 25.65 device-independent pixels |
| Much larger | 31.05 device-independent pixels |

Windows display scaling is applied after the size is chosen. Text wraps to the available space. The setting is specific to the current Windows user.

## Show or hide the background

Open the tray menu and choose **Answer background**:

- **Adaptive background:** the panel contrasts with its desktop region, and the lettering contrasts with the panel.
- **Text only, no background:** the panel is hidden and the lettering uses an adaptive color and outline.

Lumière samples colors from the selected region for contrast. This is separate from the permission-controlled flow that can inspect a window to help with a request. Contrast sampling is not text recognition and does not send the colors to a model. Windows high-contrast settings take precedence over decorative styling.

## Themes

Open **Settings → Interface theme** and select Liquid Glass, Instrument, Origami, Hologram, Living Aurora, Vision, Nucleus, Prism or Void. The selection applies immediately and is remembered. The themes are palettes for the same native app; font size, background mode and voice settings are separate preferences.

## What was checked

The Windows QA build rendered the same answer at **Very small**, **Normal** and **Much larger**, using the size selected through the app controls. In those checks the reply stayed inside the monitor work area, did not overlap the status capsule and did not take focus. All five sizes were also exercised across multiple display scales and work-area geometries in the portable layout checks. These are bounded test results, not a guarantee of placement on every desktop.
