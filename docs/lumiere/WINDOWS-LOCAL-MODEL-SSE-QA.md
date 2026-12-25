# Bounded local model event streams

[Ollama Chat Completions](https://docs.ollama.com/api/openai-chat-completions)
and the [LM Studio OpenAI-compatible API](https://lmstudio.ai/docs/developer/openai-compat)
are used through Lumière's existing OpenAI-compatible streaming generator.
The [server-sent events standard](https://html.spec.whatwg.org/multipage/server-sent-events.html#parsing-an-event-stream)
requires one appended LF per data field, and removal of the final LF on
dispatch.

The parser previously limited only the sum of the fields' value bytes.
An unterminated sequence of empty data fields therefore accumulated an
unbounded list of strings without consuming the event budget. Even nonempty
fields evaded the accounting for their delimiters. This is a local runtime
reliability issue for malformed output, not proof of any bug in either
model server.

Store the data fields in one byte buffer, including the LF for each
field. Reject additions that would exceed the limit before appending.
Keep the same per-line UTF-8 validation, CRLF handling, comment processing,
empty-data dispatch, id/retry behavior, and final LF removal. Do not change
the existing end-of-file compatibility behavior, explicit completion
terminator policy, transport routing, timeout, proxy policy or local
model selection. This is an event-buffer limit, not a general HTTP
backpressure or server-network-isolation guarantee.

Validation (25 December 2026): both changed Swift files parsed successfully.
The exact updated parser source was compiled in an isolated Swift 6.4.4
Windows executable (minimal stand-in for the parser's decoding error type).
No connection was attempted. Three fixture groups passed: 1,025th empty
data field rejected with a 1,024-byte limit; exact UTF-8 boundary,
overflow after another field, reset and completion terminator; empty
events, comments, multiline data and UTF-8/CRLF split one byte at a time.
The module cache was reused only from the previously isolated pure Swift
monitor probe: copied precompiled modules embed their original paths.
The three repository SSEParserTests regressions are added but the full
test suite and real model-server integration were not run.

Windows QA: run SSEParserTests and OpenAICompatibleGeneratorTests; if the
owner authorises testing against a local fixture server, verify a malformed
over-limit event ends generation with a decoding error, Stop still
cancels the request, valid streams end normally, and no remote fallbacks
are attempted. Verify real Ollama and LM Studio separately under the
existing network and model constraints.
