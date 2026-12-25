# Local model catalogue diagnostics

The [Ollama OpenAI model-list reference](https://docs.ollama.com/api/openai-models)
defines an empty data array for no available models. Ollama's
[native tags route](https://docs.ollama.com/api/tags) lists models and the
[error reference](https://docs.ollama.com/api/errors) distinguishes HTTP
refusals from missing resources. The
[LM Studio /v1/models reference](https://lmstudio.ai/docs/developer/openai-compat/models)
lists models visible to the server, which may depend on JIT loading.
An empty list does not prove that LM Studio has no models on disk, and a
listed model does not prove generation, vision, or offline operation.

The local catalogue path already required an explicitly recognised,
validated keyless loopback preset; however, failure mapping recognised
local servers only by the literal provider IDs ollama and lmstudio. A
renamed entry of the same kind could incorrectly recommend buying API
credit, supplying a rejected key or checking Internet connectivity.
Local catalogue context now follows the recognised entry through the
existing HTTP status and error handling. A 503 is distinguished from
failure to reach the address; neither is evidence of model absence.
The response text is fixed, without exposing error-body details.

A successful catalogue read now distinguishes no advertised available
models, a chosen name not advertised, a model advertised but unsuitable
according to local catalogue policy, and a chosen advertised model.
It does not promise inference. A malformed response is a distinct
decoding failure. The selected model, explicit tag handling and
local/hosted/embedding filters are unchanged. The actual successful
catalogue path and status are kept for the local test report, including
the existing Ollama /api/tags fallback rather than the failed /v1/models
path. No additional HTTP request, new failure code, provider, configuration
schema or fallback was introduced.

Validation on 25 December 2026: both changed Swift files passed syntax
analysis and git diff --check. A standalone native Swift 6.4.4 probe
compiled the exact original/corrected status/error sections and the new
local-model report with minimal stand-ins for unrelated types. The first
probe's baseline accent assertion failed because the PowerShell native
command output changed UTF-8 bytes when extracting the earlier source.
The original file's Git blob hash
087c8322172994b81e8a790ffd7601105c3c094c was checked against candidate
3745a5a, read directly as UTF-8 and the corrected probe ran once, exit 0.
Three groups passed: baseline alias HTTP 402 misclassification reproduced
and six local status cases corrected; four network/timeout/decoding/thrown
HTTP cases; four catalogue states with supplied endpoint/status. These
are isolated diagnostic functions, not a transport or full suite run.

Three new ModelListingTests regressions are added and the existing native
fallback regression now asserts actual endpoint/status. Run those in
authorised clean Windows QA using MockHTTPTransport: verify local presets
with renamed IDs, the empty/ineligible/missing/malformed/advertised cases,
transport failures and the actual fallback route without generation,
credentials or real provider calls. No application, VM or model server
was opened for this change.
### Renamed Ollama preset follow-up

The existing native tags fallback still used the literal provider ID
ollama. This could deny the fallback to a valid renamed Ollama preset
after a 404, or try the Ollama route on an LM Studio preset whose alias
happened to be ollama. The fallback now checks the declared local server
kind, revalidates the entry and reselects its keyless numeric loopback
configuration before constructing the same /api/tags route on that origin.
The existing 404-only, once-per-read attempt remains unchanged; no
credential, model generation request, remote route or new fallback is added.

Two additional MockHTTPTransport repository regressions cover a renamed
Ollama with 404 then a valid native model list (including its opaque ID,
status/path and absence of credentials), a native 404 with no third
request, an LM Studio alias named ollama without the tags request, and
keyed/non-loopback fixtures with no request. Both Swift files parsed and eight source-policy assertions
passed; these repository tests were **not run**. No real model
servers, network calls, VM or application were used.
