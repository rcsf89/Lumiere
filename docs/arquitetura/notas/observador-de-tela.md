# Screen observer

`Sources/LumiereRuntime/Observation/`. `ScreenObserver` is a portable actor over `AccessibilityReader` and `ScreenSource`; the detailed port is `DetailedObserver`.

## Generation and settling

- Every published observation has a generation. After an action, the previous generation is invalidated before any wait; a capture already in progress cannot publish the old generation.
- An `@eN` from a stale generation, generation `0`, or a settling window is rejected.
- The UI is considered settled on the first of a stable downsampled frame (less than 1% change after 30 ms of quiet) or an accessibility notification, up to 450 ms. Signals predating the action do not count. A nearly identical frame can also mean the effect has not started yet.
- Outside a session, capture idles and stops after 30 s.
- Canceling one subscriber does not cancel the shared capture; only canceling the last one does.

## Field values

`ObservationValuePolicy` fails closed. An editable element's `value` is released only for allowlisted roles (`AXTextField`, `AXTextArea`, `AXSearchField`, `AXComboBox`) and only if no secret indicator is present in the element, its ancestors, or its neighbors (in either direction in the flat tree). Fields without an alphabetic label or with an unknown role are also hidden, as `<hidden len=N>`.

The guarantee comes from the role and the allowlist. Label inspection (multiple languages, NFKC, handling invisible characters, common homoglyphs, and separated letters) is defense in depth: an adversarial label outside those classes may pass.

Performance: classifying 5,000 elements went from 2.27 s to 19 ms in debug (19/12/2026), using a text-keyed cache and linear passes.

## The app's own UI and hit testing

- The planner snapshot excludes Lumiere elements and their descendants, and capture excludes the app's own windows.
- Because filtering would hide the app's own button under the pointer from the gate, `hitTest(_:)` consults the **raw** snapshot and returns only facts (owner, role, own UI, secure field, generation), never `value`. The smallest-area element wins; ties favor the more restrictive element.
- Metadata delivers raw facts to the gate (focused app, focused element, per-element owner), not precomputed decisions.
- The foreground app is `.external`, `.ownProcess`, or `.unknown`. Because the query starts before the snapshot, an `.ownProcess` result with an external snapshot triggers another query.

For AX requests to the current process, see [`acessibilidade-no-proprio-processo.md`](acessibilidade-no-proprio-processo.md).
