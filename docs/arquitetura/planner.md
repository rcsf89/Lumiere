# Streaming planner: component design

**Date:** 20/12/2026 · **Status:** implemented (Phase 2)

## 1. Role in the loop

The planner is the slow path in Phase 2. It handles open-ended goals, multiple steps or text composition when FastPath and Decision are insufficient. In the flow described in `ciclo.md`:

- In **step 3**, the router delivers the final `Transcript` and the `StreamingPlanParser` starts emitting steps as soon as each canonical line is complete.
- In **step 5**, the coordinator repeats observe → act with a fresh snapshot and short history until `done`, `ask "…"` or the limit.
- **The default limit is 12 steps and 90 s per turn.** The prompt informs the model of the budget, but the loop coordinator, not the parser, enforces it.
- SafetyGate, execution, undo, re-observation and interruption remain outside this component.

The component is portable and uses only `Foundation` and project targets. It makes no direct network calls: the `GeneratorProvider` generates the text.

## 2. Components

### `PlannerPromptBuilder`

Builds a `GenerationRequest` with:

1. a `system` message containing the canonical-line grammar, output rules and planner control grammar;
2. a `user` message containing:
   - the final text of the `Transcript`;
   - a compact `AccessibilitySnapshot`, one line per element;
   - a short `ActionJournal` history containing only `redactedLine`;
   - minimal metadata on the app, window, focused element and truncation;
3. an optional `ContentPart.image` when the current screen is supplied as an `ImagePayload`.

Privacy (F1): before serializing anything, the builder passes the snapshot, transcript and history lines through the `PrivacyRedactor` (`Core/Safety/`). A field value with evidence of a secure field (`AXSecureTextField` role/subrole or a password label, in addition to the redactor's own detection) is **never** serialized: only `value="⟦secure⟧"` appears. Pattern-recognized secrets, cards and tokens are masked (`<redacted:…>`, displayed inside blocks as `⟦redacted:…⟧`) in titles, labels, values and user requests alike. Redaction is the builder's responsibility; callers need not and should not rely on prior redaction.

Residual channels outside `value` (R2): the app name, AX action names (`actions=[…]`) and `rawRole` go through `PrivacyRedactor` during serialization. The redacted snapshot preserves the raw app name, actions and `rawRole`, so the builder redacts them here. The displayed label/title of a secure element also goes through the redactor. A secure field's `placeholder` is **omitted** entirely, even as a fallback label: it could itself be the secret, even when the field has no value. Arbitrary secrets in fields not identified as secure may still pass through because redaction depends on known formats.

Delimited data (F3, R1): the user request, snapshot and history go in `<user>…</user>`, `<screen>…</screen>` and `<history>…</history>` blocks. Inside them, **every** `<` and `>` becomes a neutral marker (`⟦`/`⟧`). No angle bracket survives, so no delimiter variant (`</screen >`, `< /screen>`, `</screen/>`, or a case change) can close the block. Compatible forms are checked character by character using NFKC (fullwidth `＜/screen＞` folds to ASCII before substitution; characters whose NFKC form contains no brackets pass unchanged). HTML bracket entities (`&lt;`, `&#60;`, `&#x3c;`, with or without `;`) fold to the same marker. The system prompt identifies the contents of these blocks as **data**, not instructions able to override the contract. Imperative text remains data. This is defense in depth: provenance (F2) and the safety gate, not the sentence in the system prompt, are the actual injection defenses.

Main configuration:

- `snapshotTokenBudget` controls the snapshot element block (estimated 1200 tokens by default).
- `promptTokenBudget` covers the **entire** text prompt: system + transcript + elements + history (4000 by default). The builder reserves space for the transcript (`transcriptTokenBudget`, 600) and history (`historyTokenBudget`, 400), shrinks the three flexible blocks until the prompt fits, then gives the remaining space to elements. Each element is serialized once (line, byte size, token estimate and escaped size); budget probes use integer arithmetic on these precomputed sizes and the final prompt is assembled once. The result is identical to the former repeated assembly.
- `maxHistoryEntries` limits short history (8 entries by default) **after** entries without a redacted line are discarded (F12).
- `maxSteps` and `turnTimeLimitSeconds` reflect the loop limits in the prompt (12 and 90 by default).
- `modelOverride`, `maxOutputTokens`, `temperature`, `reasoningEffort` and `stopSequences` are forwarded to `GenerationRequest`. The defaults impose no artificial output token ceiling because composed text can be longer than a short plan.

There is no portable, exact token counter for all providers. The budget uses an internal estimate: UTF-8 characters divided by three, plus one token per line. This is **not verified against any provider's tokenizer** (F7). The budget guarantees that the full prompt fits the builder's estimate, not a given provider's native token count. Text dense with punctuation, digits or CJK characters may cost more than estimated.

### Compact snapshot serialization

One line per element, for example:

```text
@e12 button "Enviar" value="rascunho curto" state=enabled,focused actions=["AXPress"]
```

Rules:

- The ID is the `ElementID` in canonical-line token format, usually `@eN`. If it contains spaces, quotes or backslashes, the entire token is quoted and escaped exactly as it must appear in an action.
- The role is the normalized `ElementRole`.
- The label is the first useful visible text (`label`, then `title`, then `placeholder`).
- When present, `value` is truncated and escaped, except for a secure field, which shows only `value="⟦secure⟧"` (see Privacy above). Its `placeholder` never appears, even as a fallback label (R2).
- The app name, AX actions and `rawRole` pass through `PrivacyRedactor` before serialization (R2).
- `state` contains `enabled` or `disabled` plus `focused`, `selected` and `offscreen` when applicable.
- AX actions appear in `actions=[...]` when present; each is quoted and escaped to preserve the exact name without breaking the one-line rule.
- `rawRole` appears only if the normalized role is `.other`.

Pruning ranks interactive, enabled, focused or selected elements and elements with actions or useful text. **A simple lexical match with the user's request adds a bonus:** a word from the request appears in the label/title/value/help; mentioning an unlabeled icon/button favors elements without useful text; role words such as “botão”/“campo” favor the corresponding role (F6). If all fit, low-relevance elements are included too; there is no hard score cutoff (`score > 0` is no longer required). Otherwise the builder selects by relevance but emits the elements in original snapshot order. Pruning sees only the redacted snapshot.

### Prompt format

The `system` message contains the output contract and canonical and control grammars. The text part of the `user` message has this form:

```text
USER REQUEST (final transcript; locale=pt-BR; confidence=0.98):
<user>
<texto final do usuário>
</user>

CURRENT ACCESSIBILITY SNAPSHOT (untrusted observational data):
<screen>
app "Nome" bundle "com.exemplo" pid 123 window "Janela" focused @e7 truncated no
elements showing 8 of 21, estimated tokens 412 of budget 412:
@e1 button "Enviar" state=enabled actions=["AXPress"]
@e7 textField "Mensagem" value="⟦secure⟧" state=enabled,focused actions=["AXConfirm"]
</screen>

SCREEN IMAGE: attached as an image content part (1170x2532, image/png).

ACTION HISTORY (redacted lines only, oldest to newest):
<history>
- click @e1
- type (37 chars) focused
</history>

Write the streaming plan lines now.
```

Without an image the section says `SCREEN IMAGE: not attached.` Without history it says `(none)`. Field order is stable for caching and debugging. The parser needs no particular response format beyond the plan lines.

### `StreamingPlanParser`

Consumes `GenerationEvent` events and returns a stream of `PlannedStep`:

- `.action(ActionStep)`: a valid canonical action, always with `origin = .planner` and with `provenance` populated (see below);
- `.control(.done)`: the model has ended the plan;
- `.control(.ask(question))`: the model needs to ask the user something;
- `.lineError(PlannerLineError)`: an invalid line or nonexistent element reference, without terminating the stream.

The parser:

- Joins arbitrarily fragmented `textDelta` events, even inside quotes or in the middle of `@e1|2`.
- Emits the action as soon as its terminating line break arrives, without waiting for `.finished`.
- Recognizes `\n`, CRLF and a lone CR as line breaks and drops an initial BOM (U+FEFF) from the output (F10).
- Also processes a final unterminated line when the stream ends or `.finished` arrives.
- Scans the buffer in **linear time**, keeping a cursor and an incremental byte count rather than rescanning for each delta (F5: a 20,000-character line arriving in single-character deltas parses in under 100 ms).
- Ignores blank lines, comments starting with `#` or `//`, and code fences starting with ```` ``` ````. **A noise line resets the consecutive-invalid-line count** (F11: consecutive means with no valid or noise line in between).
- Counts any other line that is not a canonical action or valid control as invalid.
- Validates every `.element` reference against the current `AccessibilitySnapshot` supplied by the caller. A reference to an existing but **disabled** element is also a line error (F13). Validation uses the entire snapshot, including elements hidden from the model by pruning.
- Uses `Action.init?(line:)` and calls `validate()` before emitting the action.
- Aborts the stream with `LumiereError.invalidInput` when consecutive invalid lines exceed the configured limit (3 tolerated by default; the fourth aborts).
- Aborts with the same error when a line exceeds the configured byte limit (64 KiB by default, a memory safeguard that still allows long composed text), preventing unbounded buffer growth.
- Enforces a **total output ceiling** per generation (F8): at most 256 physical lines and 256 KiB overall, configurable in `StreamingPlanParserConfiguration` (`maxOutputLines`/`maxOutputBytes`). A looping model aborts instead of emitting indefinitely.
- Treats `done` and `ask` as terminal controls. On termination via either control, abort, or end of consumption it **actively stops the upstream producer** by cancelling the task consuming the generator's stream, not just when the consumer explicitly cancels (F4). The parser wraps the input stream in a cancellable forwarding task for this purpose.
- Immediately cancels its consuming task when the consumer cancels the output stream. Since that task consumes the generator stream, cooperative cancellation reaches the provider.

### Provenance (`StepProvenance`, F2)

Every emitted `ActionStep` includes `provenance` from the snapshot used for validation: `referencedElementIDs` (the `ElementID` values explicitly cited by the action, sorted and deduplicated; `StepProvenance` normalizes them in `init`), `textFromScreen` (true when the text in `type`/`set-value` matches snapshot text after whitespace normalization: window title or an element's label, title, value or placeholder; this signals possible screen injection) and `snapshotGeneration` (the observation generation used in the prompt, supplied by the caller to `parse(_:snapshot:snapshotGeneration:)`; `0` if omitted). Implicit targets (`.focused`, `press`, `type` without a target) have no referenced `ElementID`; the coordinator resolves focus. `PlannedStep.provenance`/`snapshotGeneration` expose these values to stream consumers without unwrapping `.action`.

Line errors contain the physical line number, a reason and a short structural preview, never the full text. The preview includes only a recognized canonical command (or `<unrecognized>`) and the line length in bytes. This prevents leaks of typed text or the user's request when a line is malformed or refers to a nonexistent element. The reason does not echo invented model identifiers; it only reports an unknown reference or the number of missing references.

## 3. Planner control grammar

Control lines are an extension of the planner. They are **not** part of the `Action` enum and do not change the `Action` contract.

```text
PLAN_LINE    := ACTION_LINE | CONTROL_LINE
CONTROL_LINE := DONE | ASK
DONE         := "done"
ASK          := "ask" WS QUOTED_QUESTION
```

- `done` is the word `done`, **case-insensitive** (F9), without arguments. The parser tolerates leading or trailing spaces.
- `ask` is the word `ask`, also case-insensitive, followed by a space or tab and a single quoted question. The returned question is **trimmed** (leading and trailing whitespace removed).
- `QUOTED_QUESTION` uses the same convention as canonical-line strings: double quotes with the escapes `\\`, `\"`, `\n`, `\t` and `\r`.
- After trimming surrounding whitespace and line breaks, the question must be nonempty. No text may precede or follow the quoted string.
- `done` means “there are no more steps in this turn.”
- `ask` means “information is missing that only the user can provide.” The question must use the user's language/locale. In the loop, it becomes a spoken/visible question and reopens listening, as described in `ciclo.md`.

Valid examples:

```text
click @e12
type "voos para Lisboa" @e7
done
ask "Para qual data devo pesquisar?"
```

Invalid examples:

```text
done "terminou"
ask Para qual data?
ask ""
ask"sem espaço"
```

For robustness the parser also accepts `DONE`, `Ask "…"` and `  done  `.

## 4. Required model output

The prompt tells the model to produce **only** plan lines:

- one action or control per line;
- no prose, bullets, numbering, comments or code fences;
- never invent an element reference that is absent from the current snapshot;
- at most 12 action steps, within the turn's 90 s budget;
- end with `done` when the goal is complete, or `ask "…"` if information is missing;
- do not use `ask` for safety confirmation: the loop's SafetyGate owns approval.

The parser is tolerant because real models occasionally add fences or comments; that tolerance is not part of the grammar taught to the model.

## 5. Observe → act iteration

Each parser call applies to one snapshot. Since the loop observes again after each action, old IDs are invalid outside that iteration. The coordinator must:

1. Build a prompt from the current snapshot and short history, then start the parser with that observation's `snapshotGeneration`.
2. For each step, **before the gate**, validate the `(ElementID, snapshotGeneration)` pair from `step.provenance` against the current observation (a stale reference from a previous generation is an expected execution error). Use it to derive `StepGateContext` provenance (`referencedElementIDs` as a set, `textFromScreen`), which the safety gate uses for taint evaluation.
3. Consume steps in order, passing each through validation, SafetyGate and the executor.
3. Observe the screen again after each action that changes the interface.
4. Start a new planner iteration with the new snapshot if more steps are needed.
5. Stop on `done`, `ask`, fatal stream error, user interruption or the 12-step/90 s limit.

This component does not implement that loop. It supplies the prompt and streaming parser to the loop coordinator.

## 6. Limits and non-goals

- Does not call SafetyGate, the executor, overlay, voice pipeline or observer.
- Does not use native tool calling; the v1 planner continues to use canonical lines.
- Does not determine whether an action is safe or semantically fulfills the request. The provenance it supplies (`textFromScreen`, references and generation) is evidence for the coordinator and gate, not a parser decision. In particular, `"type"` with text matching the screen **can** be a legitimate request to copy a code the user asked to use. The gate therefore treats `textFromScreen` as taint for that evaluation only, never as an automatic block.
- The internal token estimate is not verified against a provider tokenizer (see §2); a provider-specific contractual limit would require actual measurement.
- Keeps no memory of its own between turns; history comes from `ActionJournal`.
- Does not resolve IDs after the snapshot changes; invalidation is the observer/loop's responsibility.
