# Local model residency review — 25 December 2026

Jarvis identified a legitimate potential latency improvement: the existing
named Ollama and LM Studio presets record the server type, but Lumière does
not override its model residency duration. Keeping a model loaded can avoid
a reload between some turns; it does not speed up the first cold start or
guarantee faster generation. The proposed three-file patch applies cleanly
(`git apply --check`) to candidate 14d006f, but is deliberately **not applied**.

## Evidence and decision

- [Ollama FAQ](https://docs.ollama.com/faq) documents a five-minute default
  and server-wide `OLLAMA_KEEP_ALIVE` control. An explicit `keep_alive`
  overrides that setting. The official
  [v0.40.26 source](https://github.com/ollama/ollama/blob/v0.40.26/openai/openai.go)
  includes and forwards `keep_alive` in OpenAI Chat Completions, whereas
  [v0.13.5 source](https://github.com/ollama/ollama/blob/v0.13.5/openai/openai.go)
  does not include that field. The current public
  [OpenAI-compatible endpoint documentation](https://docs.ollama.com/api/openai-chat-completions)
  does not list the extension. Installed-version compatibility remains
  unverified.
- [LM Studio Idle TTL and Auto-Evict](https://lmstudio.ai/docs/developer/core/ttl-and-auto-evict)
  documents a configurable 60-minute JIT idle default and the `ttl` request
  field, but its example uses the API v0 endpoint and the
  [OpenAI Chat Completions payload reference](https://lmstudio.ai/docs/developer/openai-compat/chat-completions)
  does not list that extra field. Confirm the exact /v1/chat/completions
  implementation and version before relying on it. TTL is set when a
  request JIT-loads a model; this does not change models manually loaded
  without TTL.
- The proposed fixed Ollama 30-minute request overrides an operator's
  intended residency choice (up to six times the documented default). The
  proposed LM Studio 3,600-second value merely restates its documented
  default and may override an intentional shorter or longer TTL. Increased
  residence may retain RAM/VRAM, compete with other applications or model
  loads, and remain effective after Lumière closes. Eviction or memory
  pressure can still require a reload. The patch also changes shared
  presets and is not confined to the Windows settings UI.
- The existing configuration validator already recognises the local-server
  kind and allows additional canonical loopback spellings. Do not duplicate
  its host checks with a narrower ad hoc list. A configured loopback server
  is not proof of offline execution; existing origin, model and consent
  boundaries must remain intact.

## Future option, not implemented

Use the server's own default (omit the field) unless the person explicitly
chooses a bounded, finite local residency preference. A possible selector
offers 5/15/30 minutes and server-default, with a clear RAM/VRAM tradeoff in
European Portuguese; its availability must depend on verified support by
the selected server's exact endpoint and version. Validate a closed schema
and bind the choice to the selected local model/origin. Send at most the
supported server-specific field on strictly loopback, model-locked
requests; never to generic/remote endpoints. Disabling the preference
means omit future overrides, not unload another app's model or retroactively
guarantee a reduction of the existing TTL. No speculative warm-up, unload,
server reconfiguration, model download, or additional retry.

Test the default payload, explicit opt-in payload, invalid enum, canonical
loopback and wrong-origin/model rejection using fixtures. With separate
owner authorisation, measure cold and repeated time to first token (TTFT)
for the same installed model after controlled idle gaps, alongside peak and
idle RAM/VRAM and the effect on other applications. Record the observed
server version and eviction behaviour. No gain, residency effect or
compatibility with the installed server has been measured.

The review was read-only except for this note; no model, server, credentials,
application or VM were opened, no outgoing provider request was made, and no
configuration, schema or runtime code changed.
