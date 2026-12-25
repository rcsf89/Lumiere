# Computer use: how two projects do it and what we recommend for Lumiere

## Summary

1. We studied two open-source projects that control the Mac: agent-desktop (Vercel) and cua (trycua). We only read their code.
2. The fastest, safest way to “click” seldom involves the mouse: the app asks macOS to press a particular button.
3. The user's pointer stays in place, and the correct button is pressed even if the window has moved.
4. For typing, the whole text, including accents, can be inserted at once rather than key by key.
5. Dragging, hovering and clicking graphics (Figma, games) still require the real mouse.
6. In those cases, Lumiere should notify the user, act quickly, restore the pointer and stop if the user moves the mouse.
7. Unofficial Apple techniques allow more background actions. They break when macOS changes; we recommend against them.

## 1. What each project does

### 1.1 How they see the screen

| | agent-desktop | cua |
|---|---|---|
| Primary source | Accessibility (AX) tree in JSON with references | AX tree **and** capture together by default (`CUA-docs:rust/Skills/cua-driver/MACOS.md:176-220`) |
| Capture | Separate command using `/usr/sbin/screencapture` and a temporary file (`AD:system/screenshot.rs:16-64`) | In-memory ScreenCaptureKit, reusing the capture plan for 2 s (`CUA:capture.rs:4-24`) |
| Tree limit | Skeleton first, then just one branch (`--root`) | 250 nodes by default, 2,000 for the full tree; changes only with `since` (`MACOS.md:176-220`) |
| AX reads | Batched | Batched: 17 attributes per round trip (`CUA:ax/batch.rs:6-12,41-75`) |

**Chromium and Electron** build the full tree only on request; both projects request it:

- CUA waits 0.5 s for settling and up to 4 s for the tree to appear (`CUA:ax/enablement.rs:4-42`).
- AD documents a trap: the tree can be readable before *actions* work, since Chromium waits about 2 s after the request (`docs/solutions/runtime-errors/chromium-readable-tree-with-inactive-ax-actions.md:14-35`).

**Canvas surfaces** (Figma, WebGL, Monaco, xterm terminals) have no useful tree; only the image remains (`MACOS.md:221-236`).

### 1.2 How they act in the background

| Technique | Public? | Where it works, according to the projects | Reference |
|---|---|---|---|
| AX action (`AXPress`, `AXOpen`, `AXShowMenu`) | Yes | Native and most exposed web controls | `AD:actions/window_click.rs:205-270`; `CUA:tools/click.rs:693` |
| Write `AXSelectedText` or `AXValue` | Yes | Cocoa/WebKit fields; not Chromium/Electron or terminals | `CUA:tools/type_text.rs:4-24`; `AD:actions/type_text.rs:108-131` |
| Keys via `CGEvent.postToPid` | Yes | Apps generally, if the right field has internal focus | `blog/inside-macos-window-internals.md:71-73`; `AD:actions/background_keyboard.rs:1-60` |
| Mouse via `CGEvent.postToPid` | Yes, but both projects add private event data | Chromium content drops the plain event | `blog/inside-macos-window-internals.md:41`; `AD:input/mouse/window_click_pid.rs:81-139` |
| Mouse via `SLEventPostToPid` (SkyLight) | **No** | Also Chromium and Catalyst | `CUA:input/mouse.rs:4-62`; `CUA:input/skylight.rs:8-20` |
| Focus without raising the window (`SLPSPostEventRecordTo`) | **No** | Prepares the window to receive the event | `CUA:input/skylight.rs:1134-1207` |

Useful details:

- **AD never switches modes silently.** If the background path fails it returns an error, not a physical mouse action (`AD-docs:guides/headed-mode.mdx:9-13,78-86`).
- **AD's background click has two stages:** first `AXPress` on the element at the point, then the event to the process. It rejects a point covered by another window and windows that have moved or are offscreen (`AD:actions/window_click.rs:1-8,102-151`). If the private symbol is absent it sends nothing.
- **CUA's Chromium procedure** includes a synthetic offscreen click at (-1,-1), a 100 ms delay and internal event fields (`CUA:input/mouse.rs:647-795`).

CUA's stated background coverage on macOS (`CUA-docs:docs/action-support.md:35-37,67-69`):

| App type | Delivered | Refused or unproven |
|---|---|---|
| AppKit | Left, right and double click, value, text, scrolling and slider drag | Drag and drop of items |
| SwiftUI | Left click, value and menu button | The rest is unproven |
| WKWebView and Tauri | Clicks, text, keys and scrolling | Dragging (Tauri; WKWebView documents disagree) |
| Electron | Clicks, text and keys; dragging only with inspector enabled | Scrolling |

**Caveat:** CUA's typing tool description says Electron web content *refuses* background delivery (`CUA:tools/type_text.rs`), while the table says it works. One interpretation is that it depends on confirmed focus. Treat Electron as “test each app”.

### 1.3 When the physical screen is needed

| Situation | Reason |
|---|---|
| Hover | AppKit uses the real pointer position (`CUA:input/hover.rs:4-18`) |
| Drag and drop | AD only supports it in physical mode; CUA failed 5 out of 5 benchmark attempts |
| Menus and popups | Opening a menu can briefly raise the window and take keyboard focus (`CUA:tools/menu_raise.rs:4-22`) |
| Canvas, games, Blender | Only accept the global event (`blog/inside-macos-window-internals.md:129`) |

CUA sequence (`CUA:input/mouse.rs:148-309`):

1. Save the pointer position.
2. Move the pointer and allow up to 40 ms to confirm arrival.
3. Post a move event and wait 12 ms.
4. Press, wait 28 ms, release.
5. Wait 40 ms and restore the pointer.

CUA sends the global event only after confirming the foreground app **and** the exact window (`CUA:input/skylight.rs:1668-1676`). AD verifies the target before pressing and has a guard that always releases the button (`AD:actions/physical_click.rs:14-62`; `AD:input/mouse/mod.rs:130-185`).

**Restoring focus.** Both restore it and both stop if the user changed windows. CUA leaves things as they are if there was a click or modifier key within the last second (`CUA:focus_arbiter.rs:4-25,152-176`). AD tries at most 3 times (`AD-core:system/front_guard_machine.rs:1-23,86-90`).

### 1.4 How they type

| | agent-desktop | cua |
|---|---|---|
| First choice | Insert using `AXSelectedText` | Insert using `AXSelectedText` |
| Alternative | Unicode text in blocks of up to 32 UTF-16 units, to the target process only (`AD:input/keyboard/keyboard_event.rs:8-11,41-70`) | Blocks of up to 16 units, 8 ms between keys, Return and Tab as actual keys (`CUA:input/keyboard.rs:25-26,164-206`) |
| Check | Checks focus before **every** block | Refuses if focus cannot be confirmed; reads the value back when possible |
| Terminals | No special case found | Skips AX: the terminal accepts the write but the shell does not receive the text (`CUA:tools/type_text.rs:16-24`) |

- **Accents.** Unicode is included in the event and does not depend on the keyboard layout. Exception: background Chrome ignores Unicode on keycode 0, so CUA uses actual keycodes, reserving Unicode for characters with no key (`CUA:input/keyboard.rs:262-314`). **Inference:** accents are the weak spot for background Chrome. Test “ação”, “você” and “às”.
- **Paste.** Neither project types via the clipboard. CUA suggests `Cmd+V` only when an app accepts nothing else; it refuses to paste if the browser address bar has focus (`CUA:tools/hotkey.rs:68-72,353-374`). Their benchmark counts changing the clipboard as a disturbance.
- **Passwords.** Both allow writing into secure fields. AD does not read the value (`AD:tree/properties/echo_readback.rs:29-34`). CUA writes `AXValue` without sending keys and does not treat masked readback as proof of failure (`CUA:tools/set_value.rs:61,1431-1433`). **Lumiere blocks secure fields and should keep doing so** (`Sources/LumiereCore/Safety/AbsoluteBlockDetector.swift:95-117`).

### 1.5 How they show what they are doing

| | agent-desktop | cua |
|---|---|---|
| Visual | Custom pointer, click ripple, element outline and label | Themed custom pointer, trail and ripple |
| Travel time | 90 to 320 ms depending on distance (`AD-core:cursor_overlay/motion_profile.rs:5-6`; `hand_path.rs:61-76`) | Minimum 450 ms by default (`crates/cua-cursor-motion/README.md:64-72`) |
| Does action wait? | Yes, up to 900 ms (`AD-core:cursor_overlay/timing.rs:1-7`) | **No:** “Cursor motion never stalls an interaction” (`CUA-core:step_pacing.rs:27-29,82-86`) |
| Window | Click-through, above menus (`AD:system/cursor_overlay/cursor_overlay_chrome_bridge.m:92-95`) | Click-through, normal level just above target window (`CUA:cursor/overlay.rs:990-1011`) |

CUA's motion library README still says the click happens on arrival; the current code does not wait. We follow the code.

### 1.6 When the user moves the mouse or uses the keyboard

- **AD:** we found no detection of user mouse/keyboard activity during an action. There is only an inter-agent lock and the focus guard.
- **CUA:** before an action that could make a window flash, it waits for 3 s without keys or buttons and 0.5 s without pointer movement, up to 8 s total. Then it returns `user_busy` (`CUA-core:user_activity.rs:41-62`). We did not see interruption in the middle of a background action.
- **Lumiere:** already more cautious: pointer movement, clicks and keystrokes interrupt the current action.

### 1.7 Speed

| Operation | Value | Source |
|---|---|---|
| AX press | About 80 ms | Cited: `CUA:step_latency_bench.rs:22-23` |
| Read Xcode interactive elements | 262 ms (p50) | Cited: `docs/solutions/runtime-errors/2026-09-20-xcode-project-disclosure.md` (AD) |
| Read Xcode skeleton only | 175 ms (p50) | Same source |
| Read SF Symbols, interactive and skeleton | 3,064 ms and 306 ms (p50) | Cited: `.../2026-09-20-shared-clipping-state.md` (AD) |
| Type 185 characters as keystrokes | ~3,650 ms by default, 980 ms in fast mode | Cited: `CUA-docs:rust/Skills/cua-driver/EMBEDDING.md:306-308` |
| Background click in a native app (CUA) | ~40 ms plus 50 ms preparation | **Estimated** from waits |
| Background click in Chromium (CUA) | ~120 ms plus 50 ms preparation | **Estimated** |
| Physical click (CUA) | 80–120 ms excluding app switch | **Estimated** |

AD's measurements cover only three rounds; the project explicitly says these are not statistical conclusions.

**Cua Driver Bench, background on macOS** (40 attempts per tool). A “full pass” means completing the task without disturbing the user (`blog/cua-driver-bench.md`, section 2):

| Tool | Full passes | Run by |
|---|---|---|
| cua-driver | 23 (58%) | Scale AI |
| Codex Computer Use | 13 (33%) | Cua |
| agent-desktop | 8 (20%) | Scale AI |
| browser-use | 1 (3%) | Scale AI |

Cua created the tasks and is a competitor in the test; the intervals are wide. Still, even the best tool, using private APIs, failed in 4 out of 10 attempts.

### 1.8 macOS permissions

| Permission | AD | CUA | Lumiere |
|---|---|---|---|
| Accessibility | Required | Required | Required (AX and posting events) |
| Screen Recording | Only for capture | Requested by default | For capture |
| Input Monitoring | Not listed | Not listed | To detect user activity |
| Automation | Optional | For scripts | Not needed for this design |

Sources: `AD-docs:platforms/macos.mdx:9-13,37`, `MACOS.md:120-134,284-316` and `docs/pesquisa/maos-input.md`. The recommended design **requests no new permissions**.

## 2. Difference in context

**Inference.** AD and CUA were designed for agents working *behind* the user's window. With Lumiere, the user usually speaks about the *foreground* app. The focus is already correct; the hardest, most fragile part of those projects is unnecessary. For us, “background” primarily means **not moving the pointer**.

## 3. Recommended design

### 3.1 Order of preference

| Level | Mechanism | Moves pointer? | Use |
|---|---|---|---|
| 1 | **AX action** | No | Click (`AXPress`), context menu (`AXShowMenu`), open (`AXOpen`) |
| 2 | **AX text** (`AXSelectedText`; `AXValue` for full replacement) | No | Native and WebKit fields, with readback |
| 3 | **Keys to process** (public `CGEvent.postToPid`) | No | Chromium, Electron, terminals and shortcuts, with confirmed focus |
| 4 | **Use the physical screen** (global event) | Yes | Hover, drag, canvas and anything levels 1–3 do not cover |
| — | Private APIs (SkyLight) | No | **Do not adopt now** (section 3.5) |

Rules:

- **Never silently drop to level 4.** The step result states the level used and why.
- **Do not repeat an action that may have happened.** If `AXPress` timed out, the button might already have been pressed. Reread the screen first; switch levels only when certain nothing happened.
- **Treat `AXShowMenu` carefully.** AD reports that it can block while the menu is open and says not to retry (`AD-docs:platforms/macos.mdx:117`).
- **Keep `postToPid` clicking experimental.** Both projects supplement the event with private data; there is no evidence that the public-only version suffices.

### 3.2 Using the physical screen

1. Is the target app frontmost? If not, activate and verify it, with a deadline.
2. Check that the expected element is still at the point and nothing covers it (`element(at:in:)` already exists).
3. Save the pointer position and foreground app.
4. Show the Lumiere pointer moving to the point.
5. Move, press, wait 10–28 ms and release. Guarantee that the button is always released.
6. Restore pointer and focus **unless** the user intervened or the action was supposed to change apps.

For a drag, send intermediate `leftMouseDragged` points rather than jumping.

### 3.3 Interruption

The product decision in issue #59 remains and fits this design: mouse movement does not interrupt listening or thinking; **while acting**, real mouse or keyboard input stops everything. We propose no change.

An open question: if an action uses only AX and not the mouse, should simply *moving* the pointer still cancel it? At level 4 the answer should remain yes.

### 3.4 Animated pointer

It fits the existing window behind `Overlay.showPointerIntent(at:)`: click-through, above everything and already excluded from our own captures (`OverlayPanel.swift:11-23`; `ScreenCaptureKitSource.swift:225-242`).

| Aspect | Today | Proposal |
|---|---|---|
| Duration | 1.13 s | 90–200 ms depending on distance |
| Origin | Always the pill | Previous Lumiere pointer position; pill only on first use |
| AX action | Outline only | Pointer travels **alongside** the action without delaying it |
| Real mouse action | Does not wait | Wait for arrival, capped at 150 ms |
| Reduce Motion | Appears directly at the point | Keep |

**Pitfall found:** safety treats any point covered by one of our windows as Lumiere's own UI, even if click-through (`OwnProcessAccessibility.swift:28-38`). Consequences:

- **Do not** use a screen-sized pointer window as CUA does: every point click would land in “own interface”.
- Before testing the next point, hide the pointer or use `element(at:in:)`, which queries only the target app.

Any exception to this rule requires a security review.

### 3.5 Private APIs: the cost

What they add: background clicks inside Chromium and focus without raising windows. What they cost:

- **They break between releases.** CUA records a change in the authentication message between macOS 14 and 15 (`CUA:input/skylight.rs:752-789`) and in window position on macOS 27 (`CUA:input/mouse.rs:691-702`).
- **They depend on internal details** such as the position of a field in a private structure (`CUA:input/skylight.rs:713-728`).
- **They can disturb the user.** One focus record caused the user's keystrokes to be lost, so CUA stopped sending it (`CUA:input/mouse.rs:623-645`).
- **They require ongoing maintenance:** test every macOS update, detect missing symbols and have a fallback.
- **They are not accepted in the Mac App Store**, which permits only public APIs. This matters less for off-store distribution.

**Recommendation:** do not adopt. Reassess only if tests show a common case not covered by levels 1–4, then put it behind an off-by-default switch.

## 4. Rules adopted into the contract

- **Act only on the element approved** by the safety gate. An identifier such as `e12` is just the read order and can refer to a different control on the next read.
- **An `AXPress` that may have succeeded must not turn into a physical click.**

See [`contratos.md`](../arquitetura/contratos.md) §6 for details.

## 5. Licenses

**No code was copied**; this document recommends techniques, not snippets. If we ever want to reuse code (not legal advice):

| Project | License requirements |
|---|---|
| agent-desktop, Apache 2.0 | Include the license, retain attribution notices, mark modified files, and pass on `NOTICE` contents **if present**. At this commit there is no root `NOTICE`; we would still record the source in ours |
| cua, MIT | Keep the copyright notice and license text |

Specific ideas that merit credit and additional care:

- **CUA:** synthetic click at (-1,-1) for Chromium and the list of internal event fields.
- **yabai, via CUA:** focusing without raising a window. CUA credits [yabai](https://github.com/koekeishiya/yabai) (MIT) in `rust/THIRD_PARTY_NOTICES.md:20`; using this snippet would require crediting both.
- **AD:** the exact formula for pointer travel duration. Our 90–200 ms range is our own target, to be tuned by testing.

**Avoid:** CUA's optional visual-perception extension brings in **AGPL-3.0** components (`README.md:306-318`), which may require adopters to release their source code.
