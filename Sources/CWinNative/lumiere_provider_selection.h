// Non-secret OpenCode settings state. Only the exact built-in HTTPS text
// endpoints are interchangeable; this is a display hint, never permission to
// read or send a credential. The Swift binding remains authoritative.
#pragma once
#include <string>
#include <string_view>

namespace lumiere_provider_selection {
constexpr bool openCode(std::string_view label) {
    return label == "OpenCode" || label == "OpenCode (Plano Go)";
}
constexpr bool officialEndpoint(std::string_view label, std::string_view url) {
    return label == "OpenCode"
        ? (url == "https://opencode.ai/inference/anthropic" ||
           url == "https://opencode.ai/inference/openai/v1")
        : label == "OpenCode (Plano Go)" &&
          (url == "https://opencode.ai/inference/go/anthropic" ||
           url == "https://opencode.ai/inference/go/openai/v1");
}
constexpr bool savedKeyHint(std::string_view selected, std::string_view url,
                           std::string_view saved, std::string_view savedURL) {
    if (openCode(selected) || openCode(saved)) {
        return officialEndpoint(selected, url) && officialEndpoint(saved, savedURL);
    }
    return selected != "none" && selected == saved && url == savedURL;
}

// The native compiler checks these synthetic cases with no account, token or network.
static_assert(savedKeyHint("OpenCode (Plano Go)", "https://opencode.ai/inference/go/anthropic",
                           "OpenCode", "https://opencode.ai/inference/openai/v1"));
static_assert(savedKeyHint("OpenCode", "https://opencode.ai/inference/anthropic",
                           "OpenCode (Plano Go)", "https://opencode.ai/inference/go/openai/v1"));
static_assert(!savedKeyHint("OpenCode (Plano Go)", "http://opencode.ai/inference/go/anthropic",
                            "OpenCode", "https://opencode.ai/inference/anthropic"));
static_assert(!savedKeyHint("OpenCode (Plano Go)", "https://opencode.ai:8443/inference/go/anthropic",
                            "OpenCode", "https://opencode.ai/inference/anthropic"));
static_assert(!savedKeyHint("OpenCode (Plano Go)", "https://other.invalid/inference/go/anthropic",
                            "OpenCode", "https://opencode.ai/inference/anthropic"));
static_assert(!savedKeyHint("OpenCode (Plano Go)", "https://opencode.ai/inference/go/anthropic",
                            "OpenRouter", "https://openrouter.ai/api/v1"));

// Keep only non-secret drafts while the settings window is open. Changing
// the plan still invalidates the catalog ID, password input and old authorization.
struct OpenCodeDrafts {
    struct Draft { std::string url, model; };
    Draft balance, go;

    void remember(std::string_view label, std::string_view url, std::string_view model) {
        if (!officialEndpoint(label, url)) return;
        auto& draft = label == "OpenCode" ? balance : go;
        draft = {std::string(url), std::string(model)};
    }
    const Draft* find(std::string_view label) const {
        if (!openCode(label)) return nullptr;
        const auto& draft = label == "OpenCode" ? balance : go;
        return officialEndpoint(label, draft.url) ? &draft : nullptr;
    }
};
}
