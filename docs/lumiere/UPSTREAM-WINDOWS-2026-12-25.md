# Windows upstream review — 2026-12-25

## Revisions and scope

- Lumiere base: 655be52248e287c54aa6a2b97d3a465aab8ab2ad.
- Windows upstream: [e26d6d3](https://github.com/danjour/Versailles/commit/e26d6d30863adabc04348743d7370d3e45b1336e), branch feat/windows-port, compared with 64dc63b.
- 90 commits, 501 changed files (173 additions, 327 modifications, one rename), 45,658 added and 1,774 removed lines. 303 changed test files.
- This is a selective static review of changed subsystems, not an exhaustive line-level audit or proof of working Windows behavior. Many additions in the branch are specifically macOS implementations, with shared protocol defaults that return nil on unsupported platforms.

## Initial adaptations

1. **Wheel direction and distance** — upstream 48786fe. Respect the shared point contract (negative vertical toward the end); use bounded signed wheel messages and reject non-finite values; preserve the Lumiere input authorization and foreground window fences. Added numerical regression tests.
2. **Clock format** — upstream 2ed3ff2. Use the preferred system language on Windows/Linux for the hour cycle rather than the unreliable generic Foundation locale. Preserve explicit European Portuguese locale handling. Added language-based regression tests.
3. **Incomplete provider responses** — upstream 93aae70 and 0c8c3b1. Recognize termination metadata for OpenAI-compatible endpoints, Anthropic, Gemini, ChatGPT subscription and Claude Code. Unknown reasons remain unknown where the protocol does not guarantee a final reason. The guarded stream flags explicitly cut responses, preserves text already streamed, does not automatically retry filtered/cut output, and uses a localized notice rather than reporting success. This cannot retrospectively recover or undo steps already executed before a streaming model reports its final reason. Added mocked-SSE and runtime-stream regression tests.
4. **Session lock** — upstream 1a37b22. Integrated the Windows-native adaptation from Jarvis: WTS notifications, session revocation, microphone suspension, capture and new-confirmation gates; unlock never restarts the previous session. The integration fences the Swift session before the native denial callback and treats an unknown unlock state as unavailable on startup/connect. Updated synthetic-input markers in the Windows driver and native guard together, and Mac markers with their fixtures, to remove the old product-name encoding. Manual lock/unlock/RDP and UIA race validation remain necessary; the classic CLI is not covered by this WTS fence.

## Additional candidates to review separately

- Windows key names and Ctrl+Home/End mapping (af1296e); minimize/hide command must not bypass window-scope authorization.
- Reading a failure aloud and hearing a subsequent explicit invocation (0137e5b, f680448): adapt to the lazy Windows session, training admission and audio cancellation behavior.
- Negated orders and stopping an action; better interpretation of spoken follow-ups. Preserve the PT-PT grammar, explicit opt-in microphone and no automatic wake-word fallback.
- Recheck the UI button affected by Return/Space and the context around actions; detect payment/subscription disguised as follow; mask passwords during confirmation. Adapt for UI Automation and PT-PT, never reduce required confirmations. Preserve redaction, verified scope, unverified-undo ban and local transport restrictions.
- Safe handling of editing and selection, including editors that hide their contents (d8cc47e); unknown readback must stay unverified rather than be presented as successful.
- Muted/inaudible output detection: upstream implementation is macOS CoreAudio. Windows needs WASAPI-compatible verification and must remain conservative when it cannot tell.
- New context/follow-up, social actions, and accessibility calls: postpone until Windows-native UIA contracts and privacy/scope tests exist. Do not send ambiguous ambient speech or broader history to providers. Avoid wholesale replacements.

## Validation

Source review and git diff --check only at this stage. No application launch, real device interaction, VM, CI, upload, or public visibility change. The new tests must be run with the Windows build toolchain, and physical microphone lock/scroll behavior must be validated in an authorized isolated environment before release. Earlier QA counts do not validate this changed revision.

Upstream Apache-2.0 origin and notices are retained. The Lumiere application remains European Portuguese; documentation remains English.

## Additional integrated P0 work

- The Windows planner now waits for an explicit provider completion before releasing executable steps; previews remain streamed. Classic CLI planning rejects an unknown or cut finish. OpenAI-compatible rich tool calls are only finalized on a valid stop reason plus [DONE]; no fallback on a known cut.
- WTS event replay is serialized on the native UI thread, initial admission is closed, and assembly installation is serialized with the availability transition. UI Automation mutation dispatch rechecks the exact session boundary near native/COM calls; a native operation already sent cannot be undone. The classic/headless CLI WTS gap remains.
- Explicit Portuguese veto and stop phrases are recognized locally; negated scrolling stops instead of reversing. No extra actions are authorized by the new phrases.
- Password patterns are redacted before confirmation questions are truncated; likely paid subscriptions require a fresh physical approval regardless of ordinary follow preferences.
- Non-finite scroll input is rejected before moving the pointer.

The integrated changes require a fresh Windows build and regression run; syntax-only verification is not a build. In particular, the first executable Windows planner action now waits for the completion event, trading a small delay for safe rejection of an incomplete plan.
