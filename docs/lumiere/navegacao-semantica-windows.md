# Semantic navigation: Mac/Windows parity

Static review of the engine and adapters (no build or execution).

## What Windows already supports

- The UI Automation bridge exposes Tab, TabItem, MenuBar, Menu and MenuItem through the common functions. TabStrip reads visible tabs and their selection state; it recognizes tab groups within web pages as distinct from the browser's own tabs.
- TabCommands recognizes “separador” and “separadores” and positional navigation shortcuts. KnownApplications contains the Windows browser executables. WindowsInputDriver.windowsChord already maps ctrl+cmd+f to F11 and translates the known navigation and close shortcuts.
- Graphical-session action authorization remains bound to the observed window (PID, identifier and geometry), the element and the confirmation mechanism.

## Improvements in this round

- ScreenIntentResolver recognizes the PT-PT names “ecrã inteiro” and “ecrã completo” for full screen. On Windows, a matching entry visible in the window's own tree beneath a top-level menu can become a normal action step. The router does not call a mutation directly. The shortcut requires an untruncated tree, a matching PID, an exact normalized title, geometry and AXPress; it does not execute ambiguous matches. It does not open hidden menus, visit submenus or use another application's tree.
- The native adapter treats AXPress on a TabItem as a real UIA selection. An element that is disabled, off screen or lacks the SelectionItem pattern is rejected; there is no fallback to Invoke/Toggle. After Select, it checks the state when possible. A failure after dispatch is reported as an uncertain result, not as though there had been no attempt.
- The common safety path is retained, including the requirement to confirm selection before a subsequent close action. Neither the consent policy nor the credentials interface was changed.

## What must not yet be advertised as ported

1. **AXMenuCommand**: on Mac it finds direct items in unopened menus and sends AXPress within a limited time window. The common router calls the adapter directly. Simply injecting it on Windows is not enough: opening UIA menus or invoking a search result needs steps with verified identity, cancellation and authorization. The current improvement only uses items that are already visible.
2. **AXTabSearchSurface / TabSearch**: on Mac this uses native Chromium tab search, field focus and adjacent rows; it sends search keystrokes and then checks the target. The Windows session does not provide this adapter. It must distinguish ordinary web pages from internal surfaces (including different UIA processes/elements), anchor the focus and window throughout the operation, and verify selection before closing. Do not simulate Ctrl+Shift+A or send text until that evidence is available.
3. **AXNewItemMenuProbe**: Mac checks menus for creation commands, including the menu alternative when shortcuts are unsuitable. The Windows session has no equivalent. It needs a bounded search with no navigation side effects and an unambiguous window association before it can suggest creating anything.

These paths need later validation against real Windows applications: Edge, Chrome, Firefox, Explorer and applications with native menus and WinUI. Essential cases include closed menus, an incomplete tree, repeated names, focus changes, refusal/Stop and uncertain selection. None was run in this round.
