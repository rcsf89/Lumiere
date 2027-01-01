// Reviewed builds supply pins and headers via scripts/build-reviewed-whisper.py. The default tree
// has neither the SDK nor the weights. This shim compiles to refusal stubs
// unless an explicitly approved build supplies all of the required
// static-library, source and model pins. No external process or network API.
#include "lumiere_win_native.h"

#ifdef LUMIERE_REVIEWED_PIN_HEADER
#include <lumiere_reviewed_pins.h>
#endif

#if defined(LUMIERE_WITH_REVIEWED_WHISPER)

#if !defined(LUMIERE_WHISPER_MODEL_SHA256) || !defined(LUMIERE_WHISPER_MODEL_BYTES) || !defined(LUMIERE_WHISPER_MANIFEST_SHA256)
#error "The reviewed build must supply exact model size, model SHA256 and approval manifest SHA256 pins"
#endif
#if !defined(_M_X64) && !defined(__x86_64__)
#error "The reviewed manifest ABI currently targets Windows x64 only"
#endif

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <bcrypt.h>
#include <whisper.h>
#include "lumiere_speech_signal.hpp"
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <vector>

// The consulted API is whisper.cpp v1.7.6. This is an ABI reference, not a
// declaration that this old release is currently safe. Review its exact
// revision and static dependencies before approving the build.
#ifdef WHISPER_SHARED
#error "Lumiere requires statically linked Whisper and CPU-only dependencies"
#endif

namespace {
constexpr std::array<const char*, 7> languages{"pt", "en", "es", "fr", "de", "ja", "zh"};
constexpr size_t kMaxModel = 512u * 1024u * 1024u;
constexpr size_t kModelBytes = LUMIERE_WHISPER_MODEL_BYTES;
constexpr std::string_view kSha = LUMIERE_WHISPER_MODEL_SHA256;
constexpr std::string_view kManifestSha = LUMIERE_WHISPER_MANIFEST_SHA256;
constexpr size_t kMaxManifest = 64u * 1024u;
constexpr size_t kMaxAudio = 30u * 16000u * 2u;
constexpr size_t kMaxText = 16384u;
constexpr int hex(char c) {
    return c >= '0' && c <= '9' ? c-'0' :
           c >= 'a' && c <= 'f' ? c-'a'+10 : -1;
}
constexpr bool digestPinValid(std::string_view digest) {
    if (digest.size() != 64) return false;
    bool nonzero = false;
    for (char c : digest) { if (hex(c) < 0) return false; if (c != '0') nonzero = true; }
    return nonzero;
}
static_assert(kModelBytes > 0 && kModelBytes <= kMaxModel);
static_assert(digestPinValid(kSha));
static_assert(digestPinValid(kManifestSha));

bool verifyDigest(const std::vector<uint8_t>& bytes, std::string_view expected) {
    BCRYPT_ALG_HANDLE alg = nullptr;
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) != 0) return false;
    std::array<uint8_t, 32> actual{};
    // kMaxModel bounds the conversion to ULONG.
    const auto status = BCryptHash(alg, nullptr, 0, const_cast<PUCHAR>(bytes.data()),
        static_cast<ULONG>(bytes.size()), actual.data(), static_cast<ULONG>(actual.size()));
    BCryptCloseAlgorithmProvider(alg, 0);
    if (status != 0) return false;
    unsigned different = 0;
    for (size_t i = 0; i < actual.size(); ++i) {
        different |= actual[i] ^ static_cast<uint8_t>(hex(expected[2*i])*16 + hex(expected[2*i+1]));
    }
    return different == 0;
}

struct Model {
    whisper_context* engine = nullptr;
    std::mutex inference;
    ~Model() { if (engine) whisper_free(engine); }
};
struct Token { std::atomic<bool> cancel{false}; };
struct Abort {
    Token* token;
    std::chrono::steady_clock::time_point deadline;
};
bool shouldAbort(void* user) {
    auto* a = static_cast<Abort*>(user);
    return a->token->cancel.load() || std::chrono::steady_clock::now() >= a->deadline;
}
void quiet(enum ggml_log_level, const char*, void*) {}
std::once_flag logConfigured;
}

// The reviewed linker requires this symbol. A cached refusal stub cannot
// silently produce an apparently successful speech build.
extern "C" void lumiere_reviewed_whisper_v1_link_guard(void) {}
extern "C" int lumiere_win_whisper_compiled(void) { return 1; }
extern "C" int lumiere_win_whisper_resource(int kind, const uint8_t** bytes, size_t* count) {
    if (!count) return 2;
    if (bytes) *bytes = nullptr;
    *count = 0;
    const wchar_t* name = kind == 1 ? L"LUMIERE_WHISPER_APPROVAL_V1" :
                          kind == 2 ? L"LUMIERE_WHISPER_MODEL_V1" : nullptr;
    if (!name) return 2;
    // Search only this already loaded EXE, not DLLs, settings or arbitrary paths.
    HMODULE module = GetModuleHandleW(nullptr);
    if (!module) return 1;
    HRSRC res = FindResourceExW(module, MAKEINTRESOURCEW(10), name, MAKELANGID(LANG_NEUTRAL, SUBLANG_NEUTRAL));
    if (!res) return 1;
    const size_t n = SizeofResource(module, res);
    if (!n || (kind == 1 ? n > kMaxManifest : n != kModelBytes)) return 3;
    // Size-only preflight: do not map or touch any model bytes.
    if (!bytes) { *count = n; return 0; }
    HGLOBAL memory = LoadResource(module, res);
    if (!memory) return 1;
    const void* p = LockResource(memory);
    if (!p) return 1;
    *bytes = static_cast<const uint8_t*>(p); *count = n;
    return 0;
}

extern "C" int lumiere_win_whisper_verify_manifest(const uint8_t* manifest, size_t manifest_count,
                                                     const char* model_sha256, size_t model_count) {
    if (!manifest || manifest_count == 0 || manifest_count > kMaxManifest ||
        !model_sha256 || model_count != kModelBytes || kSha != model_sha256) return 3;
    try {
        const std::vector<uint8_t> copy(manifest, manifest + manifest_count);
        return verifyDigest(copy, kManifestSha) ? 0 : 3;
    } catch (...) { return 5; }
}
extern "C" int lumiere_win_whisper_open(const uint8_t* manifest, size_t manifest_count,
                                         const char* model_sha256, const uint8_t* bytes,
                                         size_t count, void** out_model) {
    if (!out_model) return 2;
    *out_model = nullptr;
    if (!bytes || count != kModelBytes) return 3;
    // Model loading also independently requires the pinned manifest; calling
    // the native open API cannot bypass the approval check.
    if (lumiere_win_whisper_verify_manifest(manifest, manifest_count, model_sha256, count) != 0) return 3;
    try {
        // Hash and parse the SAME private byte copy. No reopened file, mutable
        // path, config-selected hash, or model downloaded by this process.
        std::vector<uint8_t> copy(bytes, bytes + count);
        if (!verifyDigest(copy, kSha)) return 3;
        std::call_once(logConfigured, [] { whisper_log_set(quiet, nullptr); });
        auto params = whisper_context_default_params();
        params.use_gpu = false;
        params.flash_attn = false;
        auto model = std::make_unique<Model>();
        model->engine = whisper_init_from_buffer_with_params_no_state(copy.data(), copy.size(), params);
        if (!model->engine || !whisper_is_multilingual(model->engine) ||
            !std::all_of(languages.begin(), languages.end(), [](const char* code) {
                return whisper_lang_id(code) >= 0;
            }))
            return 3;
        // Check real model and state allocation before the voice pipeline may
        // open a microphone, not just presence of a DLL or filename.
        std::unique_ptr<whisper_state, decltype(&whisper_free_state)> probe(
            whisper_init_state(model->engine), whisper_free_state);
        if (!probe) return 5;
        *out_model = model.release();
        return 0;
    } catch (...) { return 5; }
}
extern "C" void lumiere_win_whisper_close(void* opaque) { delete static_cast<Model*>(opaque); }
extern "C" void* lumiere_win_whisper_cancel_token(void) { return new(std::nothrow) Token(); }
extern "C" void lumiere_win_whisper_cancel(void* opaque) {
    if (opaque) static_cast<Token*>(opaque)->cancel.store(true);
}
extern "C" void lumiere_win_whisper_cancel_token_free(void* opaque) { delete static_cast<Token*>(opaque); }

extern "C" int lumiere_win_whisper_decode(void* opaque, const uint8_t* pcm, size_t count,
                                          int language, void* cancel, char** out_text) {
    if (language < 0 || static_cast<size_t>(language) >= languages.size()) return 2;
    if (!out_text) return 2;
    *out_text = nullptr;
    if (!opaque || !cancel || !pcm || count == 0 || count > kMaxAudio || count % 2) return 2;
    auto* model = static_cast<Model*>(opaque);
    auto* token = static_cast<Token*>(cancel);
    if (token->cancel.load()) return 4;
    try {
        std::unique_lock<std::mutex> lock(model->inference, std::try_to_lock);
        if (!lock.owns_lock()) return 5;
        Abort abort{token, std::chrono::steady_clock::now() + std::chrono::seconds(45)};
        // A fresh inference state for every phrase. Do not retain context or
        // decoded text from previous microphone requests.
        std::unique_ptr<whisper_state, decltype(&whisper_free_state)> state(
            whisper_init_state(model->engine), whisper_free_state);
        if (!state) return 5;
        std::vector<float> samples(count / 2);
        for (size_t i = 0; i < samples.size(); ++i) {
            unsigned bits = pcm[2*i] | (static_cast<unsigned>(pcm[2*i+1]) << 8);
            const int sample = bits < 32768 ? static_cast<int>(bits) : static_cast<int>(bits)-65536;
            samples[i] = static_cast<float>(sample) / 32768.0f;
        }
        if (!lumiere_has_signal(samples.data(), samples.size())) return 6;
        // Whisper's token is "pt" for all Portuguese accents. The static
        // orthographic context is a hint, NOT proof of Portuguese dialect.
        auto params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
        params.n_threads = 4;
        params.language = languages[language];
        params.detect_language = false;
        params.translate = false;
        params.no_context = true;
        params.no_timestamps = true;
        params.print_special = false;
        params.print_progress = false;
        params.print_realtime = false;
        params.print_timestamps = false;
        params.temperature = 0.0f;
        params.temperature_inc = 0.0f;
        // The C API accepts UTF-8 bytes through const char*, while a C++20
        // u8 literal has char8_t elements. A char view of this static literal
        // preserves its exact UTF-8 spelling and lifetime across inference.
        if (language == 0) params.initial_prompt = reinterpret_cast<const char*>(u8"Português de Portugal: ecrã, ficheiro, separador, rato, telemóvel.");
        params.vad = false; // no additional unprovisioned model
        params.abort_callback = shouldAbort;
        params.abort_callback_user_data = &abort;
        const int status = whisper_full_with_state(model->engine, state.get(), params,
            samples.data(), static_cast<int>(samples.size()));
        if (token->cancel.load()) return 4;
        if (shouldAbort(&abort)) return 7;
        if (status != 0) return 5;
        if (whisper_full_lang_id_from_state(state.get()) != whisper_lang_id(languages[language])) return 6;
        std::string text;
        const int segments = whisper_full_n_segments_from_state(state.get());
        if (segments < 0 || segments > 128) return 6;
        for (int i = 0; i < segments; ++i) {
            const float silence = whisper_full_get_segment_no_speech_prob_from_state(state.get(), i);
            // Reject the ENTIRE uncertain phrase, rather than execute a partial
            // command. Numeric thresholds are provisional: validate on Rui's
            // representative Portuguese recordings before ever enabling this.
            if (!std::isfinite(silence) || silence >= 0.50f) return 6;
            const int countTokens = whisper_full_n_tokens_from_state(state.get(), i);
            double sum = 0;
            int realTokens = 0;
            if (countTokens < 0 || countTokens > 8192) return 6;
            for (int j = 0; j < countTokens; ++j) {
                if (whisper_full_get_token_id_from_state(state.get(), i, j) >= whisper_token_eot(model->engine))
                    continue;
                const float p = whisper_full_get_token_p_from_state(state.get(), i, j);
                if (!std::isfinite(p) || p < 0 || p > 1) return 6;
                sum += p;
                ++realTokens;
            }
            if (!realTokens || (sum / realTokens) < 0.65) return 6;
            const char* segment = whisper_full_get_segment_text_from_state(state.get(), i);
            if (!segment) return 5;
            size_t length = std::strlen(segment);
            if (length > kMaxText - text.size()) return 6;
            text.append(segment, length);
        }
        if (token->cancel.load()) return 4;
        if (shouldAbort(&abort)) return 7;
        auto* output = static_cast<char*>(std::malloc(text.size() + 1));
        if (!output) return 5;
        std::memcpy(output, text.c_str(), text.size() + 1);
        *out_text = output;
        return 0;
    } catch (...) { return 5; }
}

#else
// Default product: no engine, no audio handling, no external library, no file
// access, no implicit download or fallback. Opt-in flags and pins are absent.
extern "C" int lumiere_win_whisper_compiled(void) { return 0; }
extern "C" int lumiere_win_whisper_resource(int, const uint8_t** bytes, size_t* count) {
    if (bytes) *bytes = nullptr;
    if (count) *count = 0;
    return 1;
}
extern "C" int lumiere_win_whisper_verify_manifest(const uint8_t*, size_t, const char*, size_t) { return 1; }
extern "C" int lumiere_win_whisper_open(const uint8_t*, size_t, const char*, const uint8_t*,
                                         size_t, void** out_model) {
    if (out_model) *out_model = nullptr;
    return 1;
}
extern "C" void lumiere_win_whisper_close(void*) {}
extern "C" void* lumiere_win_whisper_cancel_token(void) { return nullptr; }
extern "C" void lumiere_win_whisper_cancel(void*) {}
extern "C" void lumiere_win_whisper_cancel_token_free(void*) {}
extern "C" int lumiere_win_whisper_decode(void*, const uint8_t*, size_t, int, void*, char** out_text) {
    if (out_text) *out_text = nullptr;
    return 1;
}
#endif
