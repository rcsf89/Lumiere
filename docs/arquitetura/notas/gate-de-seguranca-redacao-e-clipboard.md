# Safety gate: implementation decisions

See the [policy](../../seguranca/politica-safetygate.md) and [test vectors](../../seguranca/vetores-de-teste.md) (fixture `Tests/Fixtures/safety-vectors.json`). `SafetyGate` is a pure synchronous function with no network, model, or I/O.

## Classification

- **Shell:** without the reconstructed final line, a command is unknown and high-risk. Typed text is still subject to absolute blocks, and uncertainty does not downgrade known sabotage. Typing in fragments and pressing Return does not bypass the rule.
- **Evasion resistance:** commands and labels are normalized (invisible and full-width characters, quotes, escapes, line continuation, Cyrillic and Greek lookalikes, `${IFS}`, `${HOME}`, executable paths, wrappers such as `sudo`, `env`, and `xargs`). The shell classifier is not an interpreter: input outside covered families remains at the high-risk floor and requires confirmation; it is never simply allowed.
- **Secure fields** are also recognized by the `AXSecureTextField` role and by password or code labels, even without the target resolver's marker.
- **Labels** match on word boundaries (“apagar” does not match “pagar”).
- **A `NaN` injection score** counts as contaminated.
- **Hit-test facts** (point on a secure field or on the app's own confirmation UI) apply to clicks, scrolling, and both endpoints of a drag.
- **Security dialog:** exact bundle `com.apple.securityagent`, regardless of display name.
- **Paste** is recognized by Command+V (including with other modifiers), `AXPaste` actions, and the Colar/Paste menu item.
- **Voice:** at high risk a generic “sim” does not approve; in a contaminated session voice never approves.
- **Logs and summaries** describe the action and target without copying typed text, values, commands, or full URLs.

Accepted residual risks: the gate does not check the executable bit of an extensionless `file://`, and does not detect exfiltration split into many small pieces.

## Card numbers on the clipboard (`ClipboardClassifier`)

The classifier joins digits across separators and invisible characters and looks for 13 to 19 digits that pass the Luhn check. Mixed separators and irregular grouping are accepted because they are trivial disguises. There are just two exclusions to avoid false positives on order and tracking IDs:

1. digits adjacent to a letter or underscore (`PEDIDO4111…`);
2. a slice of a longer continuous sequence of digits.

There is no card-network prefix filter: it would miss Elo and Hipercard. When in doubt, request confirmation. Twelve-digit cards and separators such as `/`, commas, or parentheses are intentionally out of scope. The redactor, which hides data, is more conservative than the classifier.

Linear cost: 1 MB of adversarial input took 1 to 4.5 s in a debug build (development Apple Silicon Mac).

## Redactor performance

Measured in a debug build on a development Apple Silicon Mac after compiling regexes only once and skipping impossible categories with one inexpensive byte scan (results are identical to the earlier implementation):

| Measurement | Before | After |
|---|---:|---:|
| `PlannerPromptBuilder`, 100 elements | 51.4 ms | 8.4 ms |
| `PlannerPromptBuilder`, 500 elements | 234.4 ms | 31.1 ms |
| `PlannerPromptBuilder`, 2,000 elements | 924.5 ms | 117.1 ms |
| Redacting a snapshot, ×500 | 207.7 ms | 5.5 ms |

This round did not reach the 25 ms target for 500 elements.
