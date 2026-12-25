# FastPath: measurements and decision-provider formats

The FastPath design is in [`../fastpath.md`](../fastpath.md).

## Measurement (19/12/2026, development Mac)

At the time, the `../fastpath-corpus.jsonl` corpus contained 254 utterances (161 local, 36 planner, 33 ignored, 24 decision). All passed in about 19 ms total (~0.08 ms per utterance). The test fails above 5 ms per utterance.

## Decision providers (`Sources/LumiereProviders/Decision/`)

| Provider | Request | Images | Key |
|---|---|---|---|
| Jev | `POST /v1/systemone`, body `{model, state, questions, assets?}` | `assets` in plain base64 (no `data:`), with the `TypeSafe-Danger-Zone-Images` header | Header |
| Gemini Decision | `POST /v1beta/decisions`, body `{model, input, questions}` | `{type, data, mime_type}` blocks; text alone is a string | `x-goog-api-key` header |

- Multiple questions are grouped into one call over a reused HTTP/2 connection (see `../../pesquisa/latencia-jev.md`).
- The question limit is validated before any call.
- For a `noul` question, `criteria` is appended to `instructions` and the field is omitted. Jev returns 422 when `noul`'s `criteria` is a string.
- Periodic keep-warm pings were not adopted: the measured gain was close to zero.
