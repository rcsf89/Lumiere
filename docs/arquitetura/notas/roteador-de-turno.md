# Turn router

`Sources/LumiereRuntime/Routing/`: `RouteDecision.swift` (types), `DecisionBatchBuilder.swift` (constructs and interprets the batch), and `TurnRouterEngine.swift` (flow).

## Flow

1. FastPath evaluates the final transcript: execute locally or ignore.
2. If a decision is needed, send **one** `DecisionRequest` containing all questions, never one call per question. The answer produces steps, routes to the planner, or returns “ignore”.
3. Otherwise use the streaming planner.

For a click, the decision returns a normalized box (`target_box`), converted to a global point with the geometry of the **same** frame that produced the image. Without a valid box (finite, within [0, 1], not inverted) or geometry, route to the planner. Never guess a click. Only providers that accept images receive them.

## Failures

- The decision has a time budget. On expiry, abandon the call without waiting for a provider that ignores cancellation (`DecisionRaceGate`), and route to the planner.
- Without a generator the answer is “não consigo decidir”. With no keys at all, the mode is local-only; nothing is promoted to local execution.
- Caller cancellation propagates; a spontaneous `.cancelled` from a provider is an ordinary failure.

## Speculation

Only FastPath runs on the partial transcript; it never executes. Decision or planner requests may be preassembled. Reuse requires normalized text identical to the final transcript: completing the last token is not safe because the payload embeds the partial. Production does not measure the fraction of the utterance already spoken.

## Privacy in the decision batch

- A secure or hidden field is detected by combining signals (observation metadata, observer value policy, surface classifier, redactor). Its `value`, `placeholder`, and `help` are never sent.
- All outbound text passes through `PrivacyRedactor`, including the app name and utterance.
- Quotes and line breaks are escaped so a label cannot forge an element line.
