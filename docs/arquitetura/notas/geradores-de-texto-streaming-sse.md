# Text generators: SSE streaming

`GeneratorProvider` connectors built on `HTTPTransport`, with no external dependencies, for OpenAI-compatible APIs, Gemini, and Anthropic (`Sources/LumiereProviders/Generators/`).

## Decisions

- **Incremental byte-based SSE parser:** preserves multibyte UTF-8 and `\r\n` split across chunks. Limit: 8 MiB per line or event.
- **A truncated stream is an error.** OpenAI format requires `[DONE]` and Anthropic requires `message_stop`. For Gemini, closing the connection is legitimate. A 200 response with no `data:` events is also an error.
- **Model reasoning is not sent to the planner:** Gemini `thought` parts and Anthropic `thinking_delta` are ignored.
- **Keys:** Gemini uses only the `x-goog-api-key` header, never the URL. Query and fragment inherited from the `baseURL` are discarded.
- **Errors:** the configured key is replaced with `<redacted>` before general redaction and truncation to 300 characters, to cover opaque secrets echoed by the server.
- **`reasoningEffort`** is sent only in OpenAI format; other providers use a different parameter structure and would return HTTP 400.
- **Cancellation:** canceling the `Task` consuming an `AsyncThrowingStream` can end the loop without throwing. The internal task and transport are canceled regardless.

## Retired Gemini model (measured 19/12/2026)

`gemini-2.5-flash` was listed by `GET /v1beta/models` with `generateContent`, but generation returned 404 (“no longer available to new users”). Listing does not guarantee availability. The default changed to `gemini-3.5-flash-lite`; this 404 becomes `GeminiGeneratorError.modelNotFound` with only the model name. A 404 without those markers remains a generic HTTP error.

## Live tests

Optional, with `LUMIERE_LIVE=1`. Tests are skipped if the corresponding key is absent.
