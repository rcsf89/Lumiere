# Preserve exact local model catalogue identifiers

Ollama accepts [optional model namespaces](https://github.com/ollama/ollama/blob/main/docs/api.md#model-names);
the [official v0.40.26 name parser](https://github.com/ollama/ollama/blob/v0.40.26/types/model/name.go)
permits a namespace called `models`. LM Studio's
[OpenAI-compatible API](https://lmstudio.ai/docs/developer/openai-compat)
uses the selected model identifier; its [CLI](https://lmstudio.ai/docs/cli)
supports custom identifiers. By contrast, the
[Gemini API](https://ai.google.dev/api/models) defines `models/{model}`
as a resource name.

The shared catalogue parser previously removed a leading `models/` from
all IDs, even non-Gemini responses. Two distinct identifiers (for example
synthetic `models/demo:latest` and `demo:latest`) collapsed during
deduplication; one model's capabilities or explicit hosted metadata could
be misattributed and the selected name rejected or mistaken for another.
This is a demonstrated parser defect, not evidence that a real server
was contacted or a remote model used.

The parser now receives its actual provider type. Only Gemini and Gemini
Decision resource names remove that prefix; the existing Gemini text-method
filter remains separate. Native tags, OpenAI-compatible IDs and bare
arrays preserve their literal identifier. The existing model validation,
local-only origin restriction, remote/embedding exclusion, deduplication
and exact model selection are unchanged. No new fields, model requests,
load/unload, provider fallback or UI behaviour were introduced.

On 25 December 2026 both changed Swift files passed syntax analysis. An
isolated Windows Swift 6.4.4 executable used the original and updated
parser and normalization sections unchanged, with stand-ins for unrelated
provider types. Three synthetic fixture groups passed: baseline collision
reproduced then fixed with distinct hosted metadata; native tags preserve
literal namespace and display-name handling; arrays preserve non-Gemini
IDs and retain Gemini/Gemini Decision prefix/method behavior. This is
pure parse evidence, not a transport test.

Three repository ModelListingTests regressions are added but not executed
by the probe. Run them in authorised clean QA: verify both local preset
catalogues keep the exact namespace, refuse a colliding hosted identity,
verify only the selected advertised model, preserve native Ollama tags
fallback and default-tag matching, and never send credentials or inference.
No model server, application or VM was opened for this change.
