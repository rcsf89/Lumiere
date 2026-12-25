# Windows diagnostic stream control-character escaping

## Finding

Baseline 356aec9. The portable StderrLogSink promises one UTF-8 line per entry. Its old formatter redacted usual credential shapes and escaped backslashes, CR and LF, but left other C0/C1 controls and the Unicode line and paragraph separators intact. A model identifier from a response JSON string is an existing route into TextModelCallReport.logLine, WindowsTrace and StderrLogSink. This does not require the identifier to be an actual model name. A control character embedded in metadata can affect terminal rendering when the output host interprets control sequences; Unicode separators can also be interpreted as additional records by a log viewer. Redirected streams are not inherently safe. This finding was verified using synthetic strings only; it is not evidence that any actual provider or log contains such metadata.

The correction stays at the portable diagnostic formatter. Redaction remains before escaping. The category and message fields now escape C0 and C1 control scalars, U+2028 and U+2029, with readable backslash spellings; the existing CR/LF and literal-backslash spellings are preserved. Ordinary Unicode (including Portuguese accents and emoji) is retained. The final separator is still one LF, and the stderr handle/write failure path is unchanged. No provider, transport, configuration, permissions, CLI action output or real user data is changed.

Official references:

- [Microsoft console virtual terminal sequences](https://learn.microsoft.com/windows/console/console-virtual-terminal-sequences): output control sequences can alter rendering, including movement and display erasure, when virtual-terminal processing is enabled.
- [Apple Foundation newline character set](https://developer.apple.com/documentation/foundation/nscharacterset/newlines): newline characters include U+0085, U+2028 and U+2029 as well as C0 newline controls.
- [Unicode line breaking algorithm](https://www.unicode.org/reports/tr14/index.html): newline functions and line/paragraph separators have mandatory-break semantics.

## Offline evidence

- Two changed Swift files parsed successfully with the isolated Windows Swift 6.4.4 frontend. Git diff whitespace validation and ten static source checks passed: existing provider metadata-to-Windows-stderr route; escaping both fields; redaction before scalar escaping; complete specified ranges; regular Unicode retention; unchanged writer and credential redactor.
- A single native Swift 6.4.4 fixture compiled and exited 0 on Windows. The old source blob was verified against 356aec9. The fixture used the extracted exact old/new StderrLogSink formatter and the actual unchanged Redactor.redact implementation and regex rules. The original formatter retained ESC and Unicode separator characters and produced multiple Unicode newline characters. The patched formatter processed all 67 scalar values in the specified ranges, individually and combined in both category and message, with exactly one final LF and no embedded range member. It also preserved ordinary Unicode, distinguished literal escape spelling from real controls, and retained existing CR/LF and credential-redaction behaviour. The fixture emitted only plain-text pass summaries; it did not send control characters to a terminal.
- Two repository unit tests added for all ranges in both fields and compatibility with normal Unicode/literal escapes/redaction. These tests have **not** been run as part of the full package. The prior stderr failure test is unchanged.

## Limits

This is protection of record formatting and terminal-control code points covered by the specified ranges, not a complete guarantee that all diagnostic content is anonymous or that one logical record occupies one visual line at every terminal width. It does not interpret logs, remove arbitrary private text, cover every Unicode formatting character, change the existing credential-redaction patterns, or validate output adapters that bypass StderrLogSink. A dedicated dummy terminal/log-reader QA can be performed later. No full build, real application, VM, real provider, credentials, actual diagnostic log or personal data was accessed or used.
