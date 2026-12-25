# Lumière: local models on Windows (Phase A)

**Proxy and isolation:** the application rejects local model requests and catalog tests if the process has a nonempty HTTP, HTTPS or global proxy variable (`http_proxy`, `https_proxy` or `all_proxy`, in any combination of upper and lower case). Even `NO_PROXY` does not override the refusal. Values are not logged and the global environment is not changed. This check does not rule out proxies, tunnels, system filters or forwarding configured by other means. Before using real data you must test in a virtual machine with **outbound Internet access blocked** for both Lumière and the local engine. A model name or loopback address does not by itself certify offline inference.

The code already included connectors compatible with Ollama and LM Studio. Preferring a local model did not, on its own, exclude remote generators listed in the same session. The new provider policy separates these uses.

## Session configuration

Example Ollama `providers.json`. Replace `modelo-instalado` with the exact identifier of a model already available **on your computer**. These Lumière settings do not install or start the server or models.

```json
{
  "version": 1,
  "sessionProviderPolicy": "localOnly",
  "providers": [{
    "id": "ollama",
    "type": "openAICompatible",
    "model": "modelo-instalado",
    "baseURL": "http://127.0.0.1:11434/v1",
    "priority": 50,
    "enabled": true,
    "capabilities": ["textInput", "textGeneration", "streamingOutput"],
    "options": {"localServer": "ollama"}
  }]
}
```

For LM Studio, set `id` and `options.localServer` to `lmstudio`, use the local model loaded in that program, and point to `http://127.0.0.1:1234/v1` (or your chosen local port). In the Windows app's settings, a fresh installation starts in local mode with “Sem fornecedor” (no provider). Choose Ollama or LM Studio, enter the model name and save. An older file without an explicit policy does not enable cloud access. The macOS configuration format does not change.

- **No cloud fallback:** even if saved, remote providers are not added to the session, prepared or sent requests if a local model fails. Without a valid configuration for either local provider there is no generator. An unknown or null policy is invalid. On Windows, an older file with no policy field switches to local mode; on macOS, the previous behavior is preserved.
- **Destination:** only presets marked as Ollama or LM Studio, with no key and a loopback address, are accepted. `localhost` is replaced with the numeric address; requests are restricted to the chosen scheme, address and port. The dedicated network session rejects redirects and does not reuse credentials, cookies, cache or connection prewarming. A request cannot override the model identifier; explicit `:cloud` and `-cloud` suffixes are also rejected.
- **Vision:** the default is text. Add `imageInput` to the capabilities only if the loaded model accepts images. This declares a capability; it does not test it. Screen capture requires separate authorization. Local speech has its own requirements, independent of the text/vision model.
- **Limits:** this policy applies to session provider selection and transport, not to the entire application or the process listening on the port. It does not attest model weights or prevent a local server, tunnel or proxy from forwarding data. For end-to-end privacy use models already downloaded and restrict outbound network access for both processes. Do not use locally named services that redirect to remote processing. The Windows “Testar” button for both local providers validates the same address before querying the catalog, with no key, captures or redirects. A response only confirms the server responded, not that the model was loaded or run. External testing requires an explicitly saved mode change. The CLI has its own policy.

## Runtime-phase criteria (not run)

On isolated test Windows with Internet blocked for both application and engine and with the model already downloaded: confirm a text response; stop the engines and verify failure without remote requests; test a vision model with a sample image containing no personal data; confirm the text-only model does not receive the image; check behavior with a system proxy and traffic capture. None of these trials ran during the static phase.
