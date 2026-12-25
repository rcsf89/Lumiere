# Contract implementation notes

Date: 19/12/2026. These decisions fill gaps in [`contratos.md`](contratos.md) without changing the overall design.

## Model types

- **`DecisionQuestion`** is a `struct` with `instructions`, `criteria` and a nested `Kind` enum (`noul`, `choice`, `score`, `box`). The fields are explicit and the type remains `Hashable`, `Codable` and `Sendable`.
- **OS version:** `HardwareInfo.osVersion` uses portable `OSVersion` (`major`, `minor`, `patch`) rather than `OperatingSystemVersion`, keeping the portable core `Codable`, `Hashable` and `Sendable`.
- **`AccessibilityChange`** has `kind`, `app`, `element` and `at`. Its kinds are `treeChanged`, `focusChanged`, `valueChanged`, `windowCreated`, `windowClosed`, `applicationActivated` and `applicationDeactivated`.
- **`HighlightStyle`** is a portable enum (`outline`, `fill`, `pulse`) with no platform-specific color.
- **Identifiers:** `DisplayID`, `ElementID`, `ProviderID` and `SecretRef` encode as a single JSON value (a `string` or number) to keep fixtures and MCP readable.
- **`Rect.contains`** includes the maximum edges, unlike `CGRect`. Tests and AX fixtures depend on this.

## Canonical lines

- For cases without an example in `contratos.md` §3.1, the forms are `move x,y`, `drag x1,y1 x2,y2`, `activate "Nome" bundle-id pid` (or `-` without a bundle ID), `element-action @id "AXPress"` and `set-value @id "valor"`. The focused target is `focused`; elements use `@id`. Modifiers are emitted in the stable order `ctrl+opt+shift+cmd+fn`.
- **Invalid input must not crash the process:** actions also come from the planner, JSON and MCP. `KeyCombo.init` throws `LumiereError.invalidInput` for unknown keys; `Action` has `validate() throws`; `line` is a throwing getter; `init?(line:)` returns `nil`; `Decodable` fails with `DecodingError.dataCorrupted` (negative wait, `click` with `count == 0`, relative URL, unknown key, non-finite coordinate).
- The tokenizer preserves whether each token was quoted. This distinguishes a `nil` bundle (`-`) from the literal bundle `"-"` and supports an empty `ElementID` or one containing spaces.

## Provider registry and configuration

- `ProviderRegistry` routes by protocol conformance; `kind` is descriptive only. A higher-priority candidate that does not conform does not block fallback.
- `register(_:priority:)` registers an enabled provider; `register(_:priority:enabled:)` and `setEnabled(_:id:kind:)` are also available. Ties are resolved by registration order.
- `EnvironmentSecretStore` returns `nil` for references outside the documented map; writing or removing throws `LumiereError.unsupported`. `status(for:)` distinguishes `unmapped`, `missing(variable:)` and `present(variable:)` without exposing the secret.

## Secrets and HTTP

- `Secret` implements `CustomReflectable` with no children so that `Mirror` and `dump` do not expose its value.
- `HTTPRequest` and `HTTPResponse` redact `description`, `debugDescription` and `customMirror` and summarize the body as a byte count.
- The `Encodable` implementation for `HTTPRequest` redacts sensitive headers. Encoding is intentionally lossy: a decoded request must not be sent again. The body is preserved for fixtures, so encoded JSON is unsafe to log if the body contains user data.
- `Redactor` covers headers containing `key`, `token`, `secret`, `password`, `auth` and `cookie`; the `Bearer`, `Basic` and `Token` schemes; `nome=valor` pairs; and JSON fields. Assignments are redacted before schemes.
- `URLSessionTransport` uses one `URLSession` and an internal delegate because `URLSession.bytes(for:)` is unavailable in Linux `FoundationNetworking`. `send` returns status and body even outside 2xx; `stream` ends with `LumiereError.http` and a redacted preview.
- `StderrLogSink` redacts the category and message and escapes line breaks, ensuring one line per entry and preventing forged entries.

## Streams, permissions and errors

- `SpeechToTextSession.transcripts` is the session's only stream; `finishInput()` ends only the current utterance, while `cancel()` ends the stream. `AudioInput.level` and `InputDriver.userActivity` broadcast: each access creates an independent stream.
- `FakeScreenSource` emits frames with `changeRatio == nil`, because `nil` means the change was not calculated.
- `PermissionStatus.unknown` fails closed: callers require an explicit `granted`.
- `LumiereError.system(operation:code:)` carries a stable label and the system code (for example `keychain.write` and the `OSStatus`), with no secret or keychain contents.

## Portability guardrail

`scripts/check-portable.sh` looks for prohibited imports both in raw text and in a copy stripped of comments, including after `;` or with the module on the next line. It also fails on `precondition(`, `preconditionFailure(` or `fatalError(` in portable targets; exceptions require `// portable-allow-trap: <motivo>` on the same line or the line above. A false positive is preferable to a bypass.

## Compatibility

- The minimum target is macOS 14. Apple STT is guarded by `@available(macOS 26, *)`; on earlier versions the registry omits that provider.
- Tool calling is not part of the planner's `GeneratorProvider` contract; the planner works only with canonical lines.
