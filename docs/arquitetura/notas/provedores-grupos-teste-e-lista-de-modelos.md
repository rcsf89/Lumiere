# Providers: groups, connection tests, and model lists

See [`../configuracao.md`](../configuracao.md) for `providers.json` and its validation rules. This note covers the provider settings screen.

## Groups and order

Providers appear in three groups: **Decision** (required), **Text**, and **Voice**. Each has a primary and backups. The numeric `priority` remains in the file but is hidden in the UI; `move(providerID:toIndex:)` rewrites only the affected group. The schema did not change, so older files load without migration.

There are presets and two repeatable generic types (OpenAI-compatible and Anthropic-compatible). Generated identifiers contain no digits (duplicates get `-b`, `-c`, etc.) because digits made key references look like secrets to the heuristic. Only the reference `provider.<id>.apiKey` is written to the file, never the key.

## Connection test

- The default test makes an inexpensive model-list request with a 10 s deadline. The address goes through the same validator used for persistence **before** the key is read. An invalid address produces no request.
- **Jev has no free query.** The default test makes no network call. The actual request is a separate action labeled “pode custar centavos”; it runs only on click.
- The report returns one of a fixed set of failure categories (key rejected, no balance, address not found, request refused, rate limit, server error, timeout, etc.) and a Portuguese message without secrets. For refusals, the reason comes from the truncated, redacted response body.
- Each provider shows “Chave salva”, “Testado e funcionando”, or “Falhou no último teste”. Saving a new key or changing model, type, or address clears the result. Only predefined codes are persisted.

## Model lists

Listing is optional. When unavailable, the screen offers free text.

| Provider | Behavior |
|---|---|
| Gemini | Paginated (`pageSize`, `pageToken`); strips `models/` and keeps models declaring `generateContent` |
| Anthropic | Paginated (`limit`, `after_id`) |
| OpenRouter | Public list; works without a key |
| Ollama | Uses `/api/tags` if `/v1/models` does not exist |
| Jev, Gemini Decision | No list |

The limit is 25 pages; a repeated cursor ends the loop. An empty list, HTML, or an error body produces an “unavailable” message, never a silently empty list.
