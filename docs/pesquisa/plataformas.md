# Platforms: Windows/Linux equivalents of `LumierePlatform` (19/12/2026)

Contracts in the Plan (`docs/PLANO.md:26`): `ScreenSource`, `AccessibilityReader`, `InputDriver`, `AudioInput`/`AudioOutput`, `SecretStore`, `Overlay`, `HardwareProfile`.
Conventions: **[FACT]** = cited source; **[INFERENCE]** = my feasibility/risk assessment. Grades: **A** = straightforward · **B** = feasible with caveats · **C** = difficult/high risk · **D** = currently infeasible.

## 1. Contract matrix

### 1.1 Screen capture (`ScreenSource`)

| Item | macOS (today) **[FACT]** | Windows **[FACT]** | Linux **[FACT]** |
|---|---|---|---|
| API | ScreenCaptureKit `SCStream` (`benson.md §4.1`) | **Windows.Graphics.Capture** (WinRT): capture into D3D11 textures, built-in `GraphicsCapturePicker`, yellow OS border; DXGI Desktop Duplication fallback (Tailscreen porting plan) | **ScreenCast portal → PipeWire**: `CreateSession → SelectSources → Start → OpenPipeWireRemote` returns a PipeWire stream fd (official portal docs, v6) |
| Consent | System permission | OS picker (equivalent to consent) | Portal dialog; `persist_mode`/`restore_token` can remember the source |
| Multi-monitor/Retina | Yes | Yes (D3D11) | Yes via per-monitor streams; **explicit cursor mode**: hidden/embedded/metadata (portal `AvailableCursorModes`) |
| Exclude apps from frame | `excludedApplicationNames` + filter (Benson) | `SetWindowExclusionList` (Windows SDK 2026, `IGraphicsCaptureSession7`) | **No equivalent identified**; open issue (see Blurt below) |

- **Windows: A− [INFERENCE]**. One documented API, no “portal/compositor zoo” (Tailscreen). The main risk is the Swift layer (§2), not capture.
- **Linux: B [INFERENCE]**. Portal→PipeWire works with a persistent token (Blurt on Ubuntu 26.04 GNOME measured ~17 ms for `Start` with a token, first frame ~0.9 s later). Risk: compositors/backends differ. GNOME/KDE/wlroots backends do not all expose ScreenCast; hyprland/wlr provide ScreenCast+Screenshot but not RemoteDesktop (Arch Wiki backend table).

### 1.2 Accessibility tree (`AccessibilityReader`)

| Item | macOS **[FACT]** | Windows **[FACT]** | Linux **[FACT]** |
|---|---|---|---|
| API | AXUIElement BFS (Benson) | **UI Automation (UIA)**: element tree and patterns (Value, Invoke…); via WinRT/COM | **AT-SPI2** (D-Bus): accessibility-aware toolkits expose a tree; focus events (`object:state-changed:focused`) |
| Caveat | — | Electron/Chromium apps need accessibility enabled | Firefox/Chromium/Electron **appear only after `org.a11y.Status.IsEnabled = true`** and a restart; measure the cost (Blurt 26.04) |
| Password fields | `captureSecureFieldRects` (Benson) | UIA does not expose a password field's value | AT-SPI role `password text` is detectable (Blurt measured `zenity --password`) |

- **Windows: A−; Linux: B [INFERENCE]**. UIA is a direct equivalent; AT-SPI works but requires enabling accessibility globally and restarting affected apps. **Working example:** Freefall's Linux client already implements AT-SPI over D-Bus (`clients/linux/src/atspi.rs`, `atspi_dbus.rs`, `ax.rs`).

### 1.3 Mouse/keyboard input injection (`InputDriver`)

| Item | macOS **[FACT]** | Windows **[FACT]** | Linux **[FACT]** |
|---|---|---|---|
| Official route | CGEvent + AX press | Global, straightforward **SendInput** (Tailscreen: “one of the easiest items”) | **RemoteDesktop portal** (consent dialog ≈ TCC) → **libei/EIS** transport (`ConnectToEIS`, v2) or legacy `Notify*` methods |
| Alternatives | — | — | wlroots protocols (`zwp_virtual_keyboard_manager_v1`, `zwlr_virtual_pointer_manager_v1`) on Sway and others **without a dialog**; `/dev/uinput` (needs root/group/ACL) |
| Who defines the keymap? | — | OS layout | Portal/libei: **compositor** keymap; wlroots: client keymap |
| Actual 2026 coverage | — | — | RemoteDesktop in GNOME 48/51, KDE 6.5/6.8 and COSMIC 1.0; **absent** in Hyprland 0.56, labwc and Cinnamon Wayland (Lamco captures, Nov 2026) |
| XWayland | — | — | XWayland ≥23.2 translates X clients using XTEST to libei, with a portal dialog (libei docs) |

- **Windows: A [INFERENCE]**. `SendInput` is global, without pointer confinement.
- **Linux: C [INFERENCE]**. This is the hardest item across all three platforms: it depends on the compositor, the dialog, someone else's keymap and portal availability. Mitigation: three routes (portal/libei → wlroots → uinput) behind one `InputDriver`, with runtime detection and graceful degradation (e.g. observation-only mode if none responds). Unicode via keysyms falls back to Latin-1 (measured in Blurt); arbitrary text requires clipboard+Ctrl+V via the same route.

### 1.4 Audio (`AudioInput`/`AudioOutput`)

| Item | macOS **[FACT]** | Windows **[FACT]** | Linux **[FACT]** |
|---|---|---|---|
| Input | AVAudioEngine/CoreAudio tap (Benson: 16 kHz ring buffer) | **WASAPI** (first-class system loopback; per-process loopback since Win10 21H1 solves self-exclusion) | **PipeWire** (capture and playback); ALSA `default` already routes to PipeWire (`pipewire-alsa`) |
| Codec | — | — | Portable Opus (both) |

- **Windows: A; Linux: B+ [INFERENCE]** (Tailscreen: three of the six porting problems are *easier* on Windows than on macOS). The remaining Linux risk is WirePlumber/session policy, not the API.

### 1.5 Secret storage (`SecretStore`)

| Item | macOS **[FACT]** | Windows **[INFERENCE — known standard API]** | Linux **[FACT]** |
|---|---|---|---|
| Mechanism | Keychain (`com.kenveroworks.benson.byok`) | **Credential Manager** (WinCred/`CredWrite`); alternative: per-user DPAPI | **Secret Service** (D-Bus, `org.freedesktop.secrets`) via libsecret; new **Secret Portal** in xdg-desktop-portal 1.21 (asynchronous initialization) |
| Evidence | `benson.md §5` | Lumiere Plan lists “Credential Manager” (`PLANO.md:32`) | Blurt: “the key goes in the Secret Service instead of Credential Manager” |

- **Windows: A; Linux: B [INFERENCE]**. Both APIs are stable and mature; Linux relies on a secrets daemon (GNOME Keyring/KWallet). Otherwise it falls back to a mode-0600 file with a warning.

### 1.6 Overlay (HUD)

| Item | macOS **[FACT]** | Windows **[INFERENCE]** | Linux **[FACT]** |
|---|---|---|---|
| Mechanism | Floating AppKit panels (Benson HUD/pill) | Transparent topmost window (Win32/WinUI) or C# WinUI 3 shell (Tapelark: 27k lines) clipped by the Swift host | **Cannot hide overlays from capture** (no `WDA_EXCLUDEFROMCAPTURE` equivalent); native Wayland ignores “keep-above” and does not center on request (measured in Blurt). Their workaround: run under **XWayland** (`GDK_BACKEND=x11`) |
| Wayland shell layer | — | — | `wlr-layer-shell` (wlroots) exists but is compositor-specific |

- **Windows: B; Linux: C [INFERENCE]**. Keeping the overlay out of its own capture on Linux is a design constraint (position it outside the captured region, as Blurt does), not an implementation detail.

### 1.7 Hardware profile (`HardwareProfile`)

- **[INFERENCE]** Straightforward to port: `sysctl`/SystemProfiler (Mac), `GetSystemInfo` + memory query (Windows), `/proc/meminfo` + `uname` (Linux). Feeds voice onboarding (see `voz.md`).

## 2. State of Swift on Windows and Linux

### Windows **[FACTS]**

- **Official Tier 1:** “Windows is a Tier 1 platform… the Swift compiler, Swift Package Manager, and SourceKit-LSP all run natively on Windows 10.0 and later” (docs.swift.org `swiftwindows`).
- **SwiftPM/Foundation:** modern Foundation (swift-foundation) replaced the old corelibs. `URLSession` works, but there were rough edges: “less-complete FoundationNetworking” (Tailscreen) and runtime discovery by `PATH` order until the Experimental Swift SDK (Dia Browser, July 2026). The new SDK unifies packaging (static/side-by-side/bundled), supports **static linking**, SxS with an embedded manifest, and **no library evolution** (no stable Windows ABI today).
- **WinRT (WGC/UIA via projection):** two notable Swift projections: `thebrowsercompany/swift-winrt` (generates C ABI + Swift bindings, CI with Swift 6.2-RELEASE) and `tristanlabelle/swift-winrt` (generates from `.winmd`, requires Swift 5.10+; self-described as “not ready for external usage”). Upstream Swift COM interoperability work remains open (swiftlang/swift#84056, Sep 2025): **no official ergonomic interface yet**.
- **Measured cost** (Tapelark for Windows, Nov 2026): all 30/30 Swift 6.4.1 core modules built in 2 days behind `#if os(Windows)`; 1,102 tests passed. **However**, the UI required a ~27k-line C# WinUI 3 Native-AOT shell because the Windows Swift main actor “wakes on dispatch work and timers, never on window messages”. A portable Swift core is viable for Lumiere; the Windows UI probably **will not** be SwiftUI.
- **WinSDK:** `Windows.Graphics.Capture` graduated from experimental to stable in SDK 2026 (`IGraphicsCaptureSession7`, window exclusion). Generating bindings for the entire SDK tends to exceed the MSVC linker's 65,536-symbol limit (SwiftWinRT fork report), a practical build risk.

### Linux **[FACTS]**

- Swift on Linux is “mature” (Tailscreen); CI builds the core from day one (a Plan requirement).
- There is no mature portable Swift UI framework. The natural target for `LumiereLinux` is a **Swift core + thin backends via C interop** (PipeWire, AT-SPI D-Bus, libei), the same shape as Freefall's Rust client but in Swift. The risk is the availability of bindings/protocols per compositor, not the compiler.

## 3. Wayland constraints in practice

1. **[FACT]** No silent global capture: ScreenCast requires a dialog or token-based persistence (persistent Remote Desktop sessions only via the RemoteDesktop portal). (ScreenCast portal v6)
2. **[FACT]** No X11/XTEST-style global injection: use RemoteDesktop portal+libei (with consent), wlroots protocols where available, or `/dev/uinput` with kernel permission. (Lamco, libei docs)
3. **[FACT]** The compositor owns the keymap on the libei path; non-Latin-1 text is lost via keysyms.
4. **[FACT]** Global coordinates are not visible to clients (a pointer-confinement security property). Clicking “the pixel the model saw” requires mapping the PipeWire stream region into libei device space (portal `mapping_id`).
5. **[FACT]** Native Wayland currently has no primitive for keeping an overlay always on top and invisible to its own capture (Blurt measured this and worked around it with XWayland).
6. **[INFERENCE]** For Lumiere, `LumiereLinux` really is Phase 2+; the `InputDriver` contract should treat **unavailable capability** (observe-only mode/ask the user) as a normal state, not an error.

## 4. Consolidated feasibility grades

| Contract | Windows | Linux | Main risk |
|---|---|---|---|
| `ScreenSource` | A− | B | Windows: Swift layer · Linux: per-compositor portal backends |
| `AccessibilityReader` | A− | B | Global accessibility switch + app restarts (Linux) |
| `InputDriver` | A | **C** | Linux: fragmented portal/libei/wlroots/uinput support |
| `AudioInput/Output` | A | B+ | PipeWire session policy (low) |
| `SecretStore` | A | B | Secret Service daemon availability (Linux) |
| `Overlay` | B | **C** | Linux: no native hide-from-capture or keep-above |
| `HardwareProfile` | A | A | — |

**[INFERENCE]** Suggested order after macOS: Windows first (easier than Linux for capture/audio/input; only Swift+UI is harder), then Linux once the core is proven. Freefall also followed this order (Windows/Linux in preview, Mac stable).
