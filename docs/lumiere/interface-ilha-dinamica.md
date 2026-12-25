# Lumière for Windows: capsule and settings

Rui chose to retain the glass and reflections of the original Mac interface. The new identity is **star 07**: four crossed points over four stepped elements, in gold. Do not use gold on the frame, waves or controls. The color visible through the glass comes from what is behind the window, not a fixed blue tint.

## States and motion

| State | What the user sees | Rule |
| --- | --- | --- |
| “A ouvir” (listening) | Stationary star, seven light audio bars, text and a stop button. | **Only the bars change**, based on microphone level; silence produces the baseline. Do not animate the outline, star or glass. |
| “A pensar” (thinking) | Two thin arcs with different intensities and openings beside the star. | Movement does not indicate percentage complete. |
| “A trabalhar” (working) | A brief, soft band of light at the base of the capsule. | Keep text visible without changing window opacity. |
| “Concluído” (complete) | Check mark, text and a single subtle pulse on the inner outline for about 1.25 seconds. | Only on an explicit engine indication. Idle, expiry, refusal and interruption are **not** success. Do not hide a complete answer or pending decision. |
| Confirmation, interruption or error | The card retains the request and safety controls; symbols do not replace text. | Close by request identifier; a late timer must not dismiss the next card. |

The compact design occupies about **230–302 × 56 logical pixels**, centered at the top of the usable work area on the application's monitor. Secondary text and detailed decisions may need more space. Positioning accounts for DPI; the stop button's hit area is larger than its visible symbol. The native menu still offers “Parar o assistente” (stop the assistant) and refusal of the pending decision.

## Glass, settings and accessibility

- The capsule uses **per-pixel** alpha composition, a neutral smoked base and a subtle reflection. This is transparency, not a desktop screenshot, fake background or promise of acrylic blur.
- Settings retain legible controls, with more subdued window translucency (alpha 222/255). The header repeats symbol 07. The fields do not capture the screen or start the microphone.
- Without a compatible compositor, with transparency off or in high contrast, the background is opaque. In high contrast, normal capsule content uses system colors (including the star for legibility). Narrator coverage for all custom settings controls is not yet guaranteed.
- With animations off, each state retains its static name and shape; confirmation deadlines still apply. State transitions update the accessible window name without appending private request text.

## Validation status

Source review only. In a later Windows session authorized by Rui, check transparency against light, dark and text backgrounds; movement between two monitors at 100/150/200%; high contrast/reduced motion; Narrator reading the state; switching between completion, error and confirmation; and no star/outline animation while the microphone is active.

## Card-based approval (defense in depth)

The “Aprovar” (Approve) button accepts only a pointer message classified by Windows as `IMO_HARDWARE`, from an identified pointing device and without Lumière's own input marker. When origin is unknown, no approval occurs and the card remains available until its deadline. “Recusar” (Refuse), “Parar” (Stop) and the native menu refusal remain available. The card also offers an optional native view for reading and keyboard decisions, described below. Its interaction with assistive technology has not yet been tested on Windows.

The check has deliberate limitations: authorized applications with UIAccess can also be classified as `IMO_HARDWARE`. This is not a universal guarantee of human origin. The engine still checks the identifier and deadline. Verify assistive devices, touch, pen, touchpad and remote access on authorized isolated Windows. If origin is ambiguous, refuse or let the request expire instead of circumventing the check. Full Narrator compatibility is not claimed.

Official references: [GetCurrentInputMessageSource](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getcurrentinputmessagesource) and [INPUT_MESSAGE_ORIGIN_ID](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ne-winuser-input_message_origin_id). Validation remains static until authorized to run in a test environment: real click, SendInput click with and without a marker, direct message without a device origin, expiration and refusal after an injected attempt. None of these trials was run.

## Optional accessible native view

During a pending confirmation, the configured global shortcut (default: **Ctrl+Alt+Space**) and the tray option “Ler e decidir com o teclado” (read and decide with the keyboard) open a second presentation of the **same** request. They do not change its identifier, start a session or extend the deadline. The original card retains translucency and star 07; for legibility, the optional view uses standard Windows controls and system colors. If the window cannot be excluded from capture, it is not opened.

- Focus initially lands on read-only text containing the complete request and risk. Tab moves through the text, “Recusar”, “Parar” and “Aprovar”. There is no default approval. Countdown changes do not cause repeated readouts to Narrator.
- Enter/Space with focus on “Aprovar” requires a keyboard message with a Windows-accepted origin and no agent input marker. The approve button also validates pointer press and release on the same request. The deadline is rechecked before dispatch.
- A `BM_CLICK`, an approval `WM_COMMAND` or a programmatic UIA invocation cannot replace the input gesture. Refusal and stop do not impose this origin restriction. Esc and closing the window refuse the request. The window closes when the request resolves, expires or is replaced. Approval in the native view is disabled if reading space is insufficient.
- `IMO_HARDWARE` classification does not prove human origin (it can include authorized UIAccess software). Universal compatibility with screen readers, dictation, remote access or all assistive devices is not promised. Graphical training, introduced later, is a separate demonstration window as described below, never a real approval request.

### Future checks, not run

| Trial in an authorized Windows VM | Expected result |
| --- | --- |
| Keyboard shortcut/tray selection with Narrator active; Tab and Shift+Tab | Full text readable, button names and focus announced, no automatic approval. Initial focus on the text. |
| Enter on the text or another control; physical Enter/Space on Approve | Only the physical gesture on the button can approve, once and for the current ID. |
| Normal/marked SendInput, `BM_CLICK`, `WM_COMMAND`, direct key messages and InvokePattern | No approval. Check that refusal/stop remain accessible. |
| Open/close, Esc, refusal through Narrator, stop, change deadline, new request/ID | The existing request ends once; no old window or late command approves a different request. |
| Resize/reorient and change DPI/high contrast/reduced motion, with focus on text | Text and controls remain legible; approval is disabled if reading space is insufficient. |
| Capture unavailable/exclusion unsupported, window created but not shown | Do not publish private text to another HWND. The card remains protected and can expire/be refused. |
| Switch focus between target application and review view, try agent input with a request queued | Do not execute external input while a request is pending. Also test with a screen reader and remote access. |

None of these checks was run. They are acceptance criteria for the static implementation.

## Training in the interface (demonstration without effects)

In the tray, “Treino - demonstração sem efeitos” (training: demonstration without effects) lets the user explicitly select one of three synthetic previews built into the runtime: text, explicit navigation, or sensitive actions refused in the example. Choosing a different scenario closes only the previous demo and opens a new training request with its own identifier. It is an isolated native window with a distinct title and header, a read-only text area and a “Fechar” (Close) button. Tab, assistive reading and Esc remain available. It never reuses the capsule, response view, confirmation identifier or real approval controls. The sole new event is the preview request with a sequential training-only identifier and a fixed scenario (`nonce:text`, `nonce:navigation` or `nonce:sensitive`, with no action content). No window control can execute or authorize actions, send text to a provider, open the microphone or capture the screen.

Training is unavailable while a real operation is busy or a confirmation queued. A reply is accepted only for the current training request identifier; stale, invalidated or late replies beyond the local ten-second deadline are discarded. Runtime refusal displays only a neutral tray notice, without opening or focusing a window. The training window never appears over a confirmation; it closes before a real action, command bar activation, live reply or confirmation. If unavailable, the menu indicates why, and a short tray notice may appear, subject to Windows notification preferences. Star 07 is the window icon, with no animations or change to the dynamic island's glass.

Future validation (not run): open the demo offline without a provider; check Narrator, Tab, Esc and Close; repeat requests and deliver a late reply; try opening during speech preparation, execution and a queued confirmation; open a real task without reactivating the demo. Verify the window never causes an approval callback, physical/injected input, screen read, microphone use, model connection or persisted authorization.

## Local PT-PT response voice (SAPI)

Settings show a native list of SAPI **response voices** for European Portuguese, separate from recognition. The selector sits in the “Voz e comportamento” (speech and behavior) header without increasing window height. The list comes from installed metadata validated by the runtime (LANGID 0816); this is not a listening test or quality confirmation, and does not enable local dictation or prelisten. The automatic option selects a PT-PT voice according to runtime rules, not a Brazilian voice.

Opening and saving settings normally does not change the voice preference. If a previously selected voice is missing, the selector shows “Voz anterior indisponível” (previous voice unavailable). An eligible earlier remote configuration shows “Voz remota já configurada” (remote voice already configured). These placeholders preserve the choice by omitting the field on save. Only explicitly changing to “Automática PT-PT” or a listed local token includes `sapiPortugalVoiceID` (empty for automatic). The runtime must revalidate the identifier, not the display name. The list of voice names is not stored. Missing metadata is reported as unavailable, not tested playback. Identical names are distinguished by numbering; a delimited reader handles Unicode names and escaped IDs, limits length/count and rejects inconsistent metadata.

### Integration cases to confirm without real effects

| State supplied to GUI | Initial selection | JSON after saving another setting | After choosing a local option |
| --- | --- | --- | --- |
| Empty ID, PT-PT list `[a,b]`, no remote | “Automática PT-PT” | Omit `sapiPortugalVoiceID` | Exact ID of `a`/`b` |
| Saved ID `b`, list `[a,b]` | Name of `b` | Omit field | Automatic emits `""`; `a` emits `a` |
| ID `anterior`, list `[a]` | “Voz anterior indisponível” | Omit field, preserve previous value | Explicit ID `a` or `""` |
| Previously configured remote, list `[a]` | “Voz remota já configurada” | Omit field, do not change remote | ID `a` or `""`, explicitly local |
| Empty, incomplete, duplicate or out-of-range list; previous ID | Warning/previous voice unavailable | Omit field | Automatic only if chosen; runtime checks availability |
| JSON missing ID field, control not created or invalid selection | Configuration unavailable | Omit field | No valid selection, no change |

Also validate on isolated Windows: keyboard and Narrator, long/identical names and Unicode characters, language changes, opening/saving without touching the selector, removing an installed voice between opening and saving, Cancel and reopen, 100/150/200% DPI. This phase did not audition or enumerate voices on Rui's computer, build the app or run executable tests.

## Appearance: original glass, dense glass or opaque

The “Aparência” (Appearance) tray menu offers three choices independent of AI and speech settings. The original neutral smoked design remains the default; star 07 is the only gold element of the visual identity. No colors, animation or options make listening more conspicuous. Card position and dimensions, buttons and safety decisions are unchanged.

| Preference | Capsule (base/reflection alpha) | Response (base alpha) | Settings (window/header reflection alpha) |
| --- | --- | --- | --- |
| Original glass (default) | 177 / 52 | 246 | 222 / 28 |
| Denser glass (greater legibility) | 218 / 26 | 252 | 240 / 14 |
| Opaque background | 255 / no glass reflection | 255 | 255 / no glass reflection |

Values are composition parameters from 0 to 255, not contrast measurements. Legibility depends on the real background and compositor. The opaque option retains rounded corners and an outer shadow. Confirmation and error cards always use an opaque base. High contrast, Windows transparency disabled or unsupported composition override all three levels without changing the saved preference; the tray indicates when Windows enforces opacity. No option is more transparent than the original.

The choice is saved locally per installation/user profile at `HKCU\Software\Lumiere\Appearance`, DWORD value `GlassDensity` (0, 1, 2). The application only reads that key at startup; it does not create it or change global Windows settings. Only a different menu choice can write the value. A failed write preserves the active preference and displays a warning when available. Missing, invalid or wrongly typed values use the original design. The option is suspended during real requests or pending/queued confirmations; state is checked again after the menu closes. No providers, credentials, audio, authorizations, text or telemetry change.

### Regression checklist (pending validation on authorized Windows)

- New profile without the key: original glass, no value created by startup alone; verify that reopening the tray marks the correct level.
- Select dense glass, then opaque: more subdued reflections and greater opacity in the same windows. Save/reopen, choose the original and confirm that only the visual preference persists. Write failure must neither change active appearance nor create authorizations.
- Test each level against light/dark backgrounds, at 100/150/200% DPI, across monitors, with long text and system text size/zoom. Contrast, DSR and legibility still require testing; do not claim measurements or a completed accessibility rating.
- Toggle high contrast, Windows transparency and reduced motion. Require opacity when imposed, preserve the personal preference for later, and check that only audio bars move while listening, never the icon or frame. Confirm refusal/stop controls remain visible.
- Open the menu before a confirmation is queued and try selecting an appearance as the request arrives. Refuse the change; neither reuse nor dismiss the decision. Native confirmation and training retain system controls without adopting this alpha.
- Select the three training scenarios in succession: explicit labels, synthetic summary, no real effects, new identifier for each choice; an old scenario reply must not replace the current one. Try training while busy and confirm refusal does not change focus or open a window. Esc/Close affects only the demo.

This work was reviewed by reading the files and diff. No build, application run, real Windows preference changes or trials listed above were performed.
