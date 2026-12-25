# Keychain, permissions, and hardware on macOS

## Keychain (`KeychainSecretStore`)

The process signature determines which of two backends is used:

- **Data protection:** the app is signed with the `keychain-access-groups` entitlement (Developer ID distribution).
- **Login keychain:** builds without the entitlement (local signing, development, and tests).

Automatic mode checks the entitlements before making any calls. A probe read is not sufficient: without the entitlement, it returns “item not found”, making every saved key appear absent.

In the login keychain, an item is bound to the `cdhash` of the build that created it. The app therefore never opens a keychain dialog or updates an item it cannot read (it writes its own copy). `KeychainHandoff` transfers copies to the new build at installation. Secrets never appear in logs or errors.

## Permission panes in macOS 27

The deep link stays the same across versions; the pane's display name changes.

| macOS | Pane for controlling other apps |
|---|---|
| Through 26 | Accessibility |
| 27.0 to 27.2 | Device Control and Data Access (Controle de Dispositivo e Acesso a Dados) |
| 27.3 | System & App Protection Override |

The anchor is `Privacy_Accessibility`. `Privacy_AccessibilityApps`, present in 27.3, lists assistive apps with an Apple entitlement and is not used. The other anchors are `Privacy_ScreenCapture`, `Privacy_Microphone`, `Privacy_SpeechRecognition`, and `Privacy_ListenEvent`. The app only opens the pane; it never clicks or grants approval.

## API details

- Accessibility, Screen Recording, and Input Monitoring checks return booleans and cannot distinguish “never asked” from “denied”.
- Before requesting microphone or speech-recognition access, the app checks that the bundle contains the usage description. Without it, the framework terminates the process.
- `kAXTrustedCheckOptionPrompt` is a C global rejected by strict Swift 6; the code uses the literal `"AXTrustedCheckOptionPrompt"`.
- Permission-dependent tests must run in a graphical session (see [`../testhost.md`](../testhost.md)). SSH gives a false negative.

## Hardware

Chip, architecture, RAM, and core count come from `sysctl`. When `hw.optional.neural_engine` is absent (as on an M1 running macOS 27.3), the app assumes a Neural Engine on every `arm64` system. This is a heuristic.
