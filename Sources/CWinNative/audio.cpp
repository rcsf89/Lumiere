// WASAPI capture/render + SAPI speech synthesis.
//
// Threading model:
//  - input: a dedicated capture thread owns the IAudioClient; stop() sets
//    an atomic flag and joins.
//  - output: the caller's thread owns the IAudioClient (open/write/drain/
//    stop/close are expected on one thread); a mutex serializes the
//    WASAPI calls so stop() from another thread can interrupt a blocked
//    write within one sleep tick.
//  - SAPI: synchronous Speak() into a SpMemoryStream; PCM is copied out.

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "versailles_win_native.h"
#include "com_ptr.h"

#include <windows.h>
#include <objbase.h>
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <ksmedia.h>
#include <sapi.h>

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

// CLSID_MMDeviceEnumerator / IID_IMMDeviceEnumerator are not provided by
// any SDK import lib on this toolchain; the IID comes from __uuidof and
// the CLSID is a stable, documented constant.
const GUID kClsidMMDeviceEnumerator = {
    0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}
};

bool createDeviceEnumerator(ComPtr<IMMDeviceEnumerator>& enumerator) {
    return SUCCEEDED(CoCreateInstance(kClsidMMDeviceEnumerator, nullptr, CLSCTX_ALL,
                                      __uuidof(IMMDeviceEnumerator), ppv(enumerator))) && enumerator;
}

bool ensureThreadCOM() {
    const HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    return hr == S_OK;
}

// Parsed view of a WAVEFORMATEX / WAVEFORMATEXTENSIBLE we can consume.
struct PcmFormat {
    int sampleRate = 0;
    int channels = 0;
    bool isFloat = false;   // IEEE float (32-bit expected)
    bool isPcm16 = false;   // integer PCM, 16-bit
};

PcmFormat describeFormat(const WAVEFORMATEX* wfx) {
    PcmFormat out;
    if (!wfx) return out;
    out.sampleRate = wfx->nSamplesPerSec;
    out.channels = wfx->nChannels;
    if (wfx->wFormatTag == WAVE_FORMAT_EXTENSIBLE && wfx->cbSize >= sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX)) {
        const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(wfx);
        if (IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT)) {
            out.isFloat = wfx->wBitsPerSample == 32;
        } else if (IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_PCM)) {
            out.isPcm16 = wfx->wBitsPerSample == 16;
        }
    } else if (wfx->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) {
        out.isFloat = wfx->wBitsPerSample == 32;
    } else if (wfx->wFormatTag == WAVE_FORMAT_PCM) {
        out.isPcm16 = wfx->wBitsPerSample == 16;
    }
    return out;
}

void reportError(versailles_win_audio_error_callback onError, void* context, int32_t code, const char* message) {
    if (onError) onError(code, message, context);
}

// Reads `frames` interleaved source frames into a float buffer with
// `dstChannels` channels at `srcRate` (channel conversion happens here).
void framesToChannelFloats(const uint8_t* src, size_t frames, const PcmFormat& srcFormat,
                           int dstChannels, std::vector<float>& out) {
    out.resize(frames * static_cast<size_t>(dstChannels));
    const int srcChannels = srcFormat.channels;
    for (size_t f = 0; f < frames; ++f) {
        const uint8_t* frame = src + f * static_cast<size_t>(srcChannels) * (srcFormat.isFloat ? 4 : 2);
        float mono = 0.0f;
        for (int c = 0; c < srcChannels; ++c) {
            float v;
            if (srcFormat.isFloat) {
                std::memcpy(&v, frame + static_cast<size_t>(c) * 4, 4);
            } else {
                int16_t s = 0;
                std::memcpy(&s, frame + static_cast<size_t>(c) * 2, 2);
                v = static_cast<float>(s) / 32768.0f;
            }
            mono += v;
            // Per-channel copy only pays off when counts already match.
            if (dstChannels == srcChannels) out[f * dstChannels + c] = v;
        }
        mono /= static_cast<float>(srcChannels > 0 ? srcChannels : 1);
        if (dstChannels == 1) {
            out[f] = mono;
        } else if (dstChannels != srcChannels) {
            for (int c = 0; c < dstChannels; ++c) out[f * dstChannels + c] = mono;
        }
    }
}

// Linear-interpolating resampler: srcRate -> dstRate, per channel.
void resampleLinear(const std::vector<float>& src, size_t srcFrames, int channels,
                    int srcRate, int dstRate, std::vector<float>& dst) {
    if (srcRate <= 0 || dstRate <= 0 || srcFrames == 0) {
        dst.clear();
        return;
    }
    const double ratio = static_cast<double>(srcRate) / static_cast<double>(dstRate);
    const size_t dstFrames = static_cast<size_t>(std::ceil(static_cast<double>(srcFrames) / ratio)) + 1;
    dst.resize(dstFrames * static_cast<size_t>(channels));
    for (size_t o = 0; o < dstFrames; ++o) {
        const double pos = static_cast<double>(o) * ratio;
        const size_t i0 = static_cast<size_t>(pos);
        const size_t i1 = std::min(i0 + 1, srcFrames - 1);
        const double frac = pos - static_cast<double>(i0);
        for (int c = 0; c < channels; ++c) {
            const float a = src[i0 * channels + c];
            const float b = src[i1 * channels + c];
            dst[o * channels + c] = static_cast<float>(a + (b - a) * frac);
        }
    }
}

float rmsLevel(const std::vector<float>& samples) {
    if (samples.empty()) return 0.0f;
    double sum = 0.0;
    for (float v : samples) {
        const double d = std::min(1.0, std::max(-1.0, static_cast<double>(v)));
        sum += d * d;
    }
    return static_cast<float>(std::min(1.0, std::sqrt(sum / static_cast<double>(samples.size()))));
}

int16_t floatToPcm16(float v) {
    const float clamped = std::min(1.0f, std::max(-1.0f, v));
    return static_cast<int16_t>(clamped * 32767.0f);
}

// ---------------------------------------------------------------- input ----

struct AudioInputState {
    std::atomic<bool> stop{false};
    HANDLE thread = nullptr;
    DWORD threadId = 0;
    int targetRate = 0;
    int targetChannels = 0;
    versailles_win_audio_chunk_callback onChunk = nullptr;
    versailles_win_audio_error_callback onError = nullptr;
    void* context = nullptr;
};

DWORD WINAPI audioInputThreadProc(LPVOID param) {
    auto* state = static_cast<AudioInputState*>(param);
    const bool didInitCOM = ensureThreadCOM();

    ComPtr<IMMDeviceEnumerator> enumerator;
    ComPtr<IMMDevice> device;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioCaptureClient> capture;
    WAVEFORMATEX* mixWfx = nullptr;

    auto fail = [&](int32_t code, const char* message) {
        reportError(state->onError, state->context, code, message);
    };

    if (!createDeviceEnumerator(enumerator)) {
        fail(1, "audio input: MMDeviceEnumerator unavailable");
        goto done;
    }
    {
        HRESULT hr = enumerator->GetDefaultAudioEndpoint(eCapture, eCommunications, device.out());
        if (FAILED(hr) || !device) {
            hr = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, device.out());
        }
        if (FAILED(hr) || !device) {
            fail(1, "audio input: no capture endpoint");
            goto done;
        }
    }
    if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                                reinterpret_cast<void**>(client.out()))) || !client) {
        fail(2, "audio input: IAudioClient activation failed");
        goto done;
    }
    if (FAILED(client->GetMixFormat(&mixWfx)) || !mixWfx) {
        fail(3, "audio input: GetMixFormat failed");
        goto done;
    }
    {
        const PcmFormat srcFormat = describeFormat(mixWfx);
        if ((!srcFormat.isFloat && !srcFormat.isPcm16) || srcFormat.sampleRate <= 0 || srcFormat.channels <= 0) {
            fail(4, "audio input: unsupported mix format");
            goto done;
        }
        if (FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 0, 0, mixWfx, nullptr))) {
            fail(5, "audio input: IAudioClient::Initialize failed");
            goto done;
        }
        if (FAILED(client->GetService(__uuidof(IAudioCaptureClient),
                                      reinterpret_cast<void**>(capture.out()))) || !capture) {
            fail(6, "audio input: IAudioCaptureClient unavailable");
            goto done;
        }
        if (FAILED(client->Start())) {
            fail(7, "audio input: IAudioClient::Start failed");
            goto done;
        }

        const int targetChannels = state->targetChannels > 0 ? state->targetChannels : 1;
        std::vector<float> channelFloats;
        std::vector<float> resampled;
        std::vector<int16_t> pcm;

        while (!state->stop.load(std::memory_order_relaxed)) {
            BYTE* data = nullptr;
            UINT32 frames = 0;
            DWORD flags = 0;
            UINT64 devicePosition = 0;
            UINT64 qpcPosition = 0;
            const HRESULT hr = capture->GetBuffer(&data, &frames, &flags, &devicePosition, &qpcPosition);
            if (hr == AUDCLNT_S_BUFFER_EMPTY) {
                Sleep(5);
                continue;
            }
            if (FAILED(hr)) {
                if (!state->stop.load(std::memory_order_relaxed)) {
                    fail(8, "audio input: GetBuffer failed");
                    Sleep(10);
                }
                continue;
            }
            if (frames == 0) {
                capture->ReleaseBuffer(0);
                continue;
            }

            const bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0 || data == nullptr;
            const size_t srcFrameBytes = static_cast<size_t>(srcFormat.channels) * (srcFormat.isFloat ? 4 : 2);
            std::vector<uint8_t> silenceStorage;
            const uint8_t* effectiveSrc = data;
            if (silent) {
                silenceStorage.assign(frames * srcFrameBytes, 0);
                effectiveSrc = silenceStorage.data();
            }

            framesToChannelFloats(effectiveSrc, frames, srcFormat, targetChannels, channelFloats);
            resampleLinear(channelFloats, frames, targetChannels,
                           srcFormat.sampleRate, state->targetRate, resampled);

            const size_t outSamples = resampled.size();
            pcm.resize(outSamples);
            for (size_t i = 0; i < outSamples; ++i) {
                pcm[i] = floatToPcm16(resampled[i]);
            }
            if (state->onChunk && outSamples > 0) {
                state->onChunk(pcm.data(), outSamples, rmsLevel(resampled),
                               state->targetRate, targetChannels, state->context);
            }
            capture->ReleaseBuffer(frames);
        }
        client->Stop();
    }

done:
    if (mixWfx) CoTaskMemFree(mixWfx);
    capture.reset();
    client.reset();
    device.reset();
    enumerator.reset();
    if (didInitCOM) CoUninitialize();
    return 0;
}

// --------------------------------------------------------------- output ----

struct AudioOutputState {
    std::atomic<bool> stop{false};
    std::mutex mutex;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioRenderClient> render;
    WAVEFORMATEX* mixWfx = nullptr;
    PcmFormat mixFormat;
    UINT32 bufferFrames = 0;
    bool didInitCOM = false;
    int srcRate = 0;
    int srcChannels = 0;
};

// Converts interleaved int16 input (srcRate/srcChannels) into interleaved
// float at the mix format's rate/channels.
void pcm16ToMixFloats(const int16_t* samples, size_t sampleCount, int srcRate, int srcChannels,
                      const PcmFormat& mix, std::vector<float>& out) {
    const size_t frames = srcChannels > 0 ? sampleCount / static_cast<size_t>(srcChannels) : 0;
    std::vector<float> srcFloat(frames * static_cast<size_t>(srcChannels));
    for (size_t i = 0; i < srcFloat.size(); ++i) {
        srcFloat[i] = static_cast<float>(samples[i]) / 32768.0f;
    }
    PcmFormat srcAsFloat = mix;  // reuse channel logic with float source
    srcAsFloat.isFloat = true;
    srcAsFloat.isPcm16 = false;
    srcAsFloat.sampleRate = srcRate;
    srcAsFloat.channels = srcChannels;

    // framesToChannelFloats expects raw bytes; feed via a byte view.
    std::vector<uint8_t> bytes(srcFloat.size() * 4);
    for (size_t i = 0; i < srcFloat.size(); ++i) {
        std::memcpy(bytes.data() + i * 4, &srcFloat[i], 4);
    }
    std::vector<float> channelFloats;
    framesToChannelFloats(bytes.data(), frames, srcAsFloat, mix.channels, channelFloats);
    resampleLinear(channelFloats, frames, mix.channels, srcRate, mix.sampleRate, out);
}

void quantizeMixFloats(const std::vector<float>& floats, size_t srcOffset, const PcmFormat& mix,
                       uint8_t* dst, size_t frames) {
    const size_t total = frames * static_cast<size_t>(mix.channels);
    if (mix.isFloat) {
        std::memcpy(dst, floats.data() + srcOffset, total * 4);
        return;
    }
    for (size_t i = 0; i < total; ++i) {
        const int16_t v = floatToPcm16(floats[srcOffset + i]);
        std::memcpy(dst + i * 2, &v, 2);
    }
}

} // namespace

extern "C" {

void* versailles_win_audio_input_start(
    int target_sample_rate,
    int target_channels,
    versailles_win_audio_chunk_callback on_chunk,
    versailles_win_audio_error_callback on_error,
    void* context) {
    try {
        if (target_sample_rate <= 0 || !on_chunk) return nullptr;
        auto* state = new AudioInputState();
        state->targetRate = target_sample_rate;
        state->targetChannels = target_channels > 0 ? target_channels : 1;
        state->onChunk = on_chunk;
        state->onError = on_error;
        state->context = context;
        state->thread = CreateThread(nullptr, 0, audioInputThreadProc, state, 0, &state->threadId);
        if (!state->thread) {
            delete state;
            return nullptr;
        }
        return state;
    } catch (...) {
        return nullptr;
    }
}

void versailles_win_audio_input_stop(void* handle) {
    try {
        auto* state = static_cast<AudioInputState*>(handle);
        if (!state) return;
        state->stop.store(true, std::memory_order_relaxed);
        if (state->thread) {
            WaitForSingleObject(state->thread, 10000);
            CloseHandle(state->thread);
        }
        delete state;
    } catch (...) {
    }
}

int versailles_win_has_microphone(void) {
    try {
        if (!ensureThreadCOM()) return 0;
        ComPtr<IMMDeviceEnumerator> enumerator;
        ComPtr<IMMDevice> device;
        int result = 0;
        if (createDeviceEnumerator(enumerator)) {
            if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, device.out())) && device) {
                result = 1;
            } else {
                if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture, eCommunications, device.out())) && device) {
                    result = 1;
                }
            }
        }
        device.reset();
        enumerator.reset();
        CoUninitialize();
        return result;
    } catch (...) {
        return 0;
    }
}

void* versailles_win_audio_output_open(int sample_rate, int channels) {
    try {
        if (sample_rate <= 0 || channels <= 0) return nullptr;
        auto* state = new AudioOutputState();
        state->srcRate = sample_rate;
        state->srcChannels = channels;
        state->didInitCOM = ensureThreadCOM();

        ComPtr<IMMDeviceEnumerator> enumerator;
        ComPtr<IMMDevice> device;
        if (!createDeviceEnumerator(enumerator)) goto fail;
        if (FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, device.out())) || !device) goto fail;
        if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                                    reinterpret_cast<void**>(state->client.out()))) || !state->client) goto fail;
        if (FAILED(state->client->GetMixFormat(&state->mixWfx)) || !state->mixWfx) goto fail;
        state->mixFormat = describeFormat(state->mixWfx);
        if ((!state->mixFormat.isFloat && !state->mixFormat.isPcm16) || state->mixFormat.sampleRate <= 0) goto fail;
        if (FAILED(state->client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 0, 0, state->mixWfx, nullptr))) goto fail;
        if (FAILED(state->client->GetService(__uuidof(IAudioRenderClient),
                                             reinterpret_cast<void**>(state->render.out()))) || !state->render) goto fail;
        if (FAILED(state->client->GetBufferSize(&state->bufferFrames)) || state->bufferFrames == 0) goto fail;
        if (FAILED(state->client->Start())) goto fail;
        return state;

    fail:
        if (state->mixWfx) { CoTaskMemFree(state->mixWfx); state->mixWfx = nullptr; }
        state->render.reset();
        state->client.reset();
        if (state->didInitCOM) { CoUninitialize(); state->didInitCOM = false; }
        delete state;
        return nullptr;
    } catch (...) {
        return nullptr;
    }
}

int versailles_win_audio_output_write(void* handle, const int16_t* samples, size_t sample_count) {
    try {
        auto* state = static_cast<AudioOutputState*>(handle);
        if (!state || !samples || state->srcChannels <= 0) return -1;
        if (sample_count == 0) return 0;
        const size_t frames = sample_count / static_cast<size_t>(state->srcChannels);
        if (frames == 0) return 0;
        const size_t consumed = frames * static_cast<size_t>(state->srcChannels);

        std::vector<float> mixFloats;
        std::lock_guard<std::mutex> lock(state->mutex);
        pcm16ToMixFloats(samples, consumed, state->srcRate, state->srcChannels,
                         state->mixFormat, mixFloats);
        const size_t mixChannels = static_cast<size_t>(state->mixFormat.channels);
        size_t producedFrames = 0;
        const size_t totalFrames = mixFloats.size() / mixChannels;

        while (producedFrames < totalFrames && !state->stop.load(std::memory_order_relaxed)) {
            UINT32 padding = 0;
            if (FAILED(state->client->GetCurrentPadding(&padding))) return -1;
            const UINT32 avail = state->bufferFrames > padding ? state->bufferFrames - padding : 0;
            if (avail == 0) {
                Sleep(10);
                continue;
            }
            const size_t chunkFrames = std::min<size_t>(avail, totalFrames - producedFrames);
            BYTE* dest = nullptr;
            if (FAILED(state->render->GetBuffer(static_cast<UINT32>(chunkFrames), &dest)) || !dest) return -1;
            quantizeMixFloats(mixFloats, producedFrames * mixChannels, state->mixFormat,
                              dest, chunkFrames);
            if (FAILED(state->render->ReleaseBuffer(static_cast<UINT32>(chunkFrames), 0))) return -1;
            producedFrames += chunkFrames;
        }
        if (state->stop.load(std::memory_order_relaxed) || producedFrames < totalFrames) return -1;
        return static_cast<int>(consumed);
    } catch (...) {
        return -1;
    }
}

void versailles_win_audio_output_drain(void* handle) {
    try {
        auto* state = static_cast<AudioOutputState*>(handle);
        if (!state) return;
        const double bufferSeconds = state->mixFormat.sampleRate > 0
            ? static_cast<double>(state->bufferFrames) / state->mixFormat.sampleRate
            : 1.0;
        const auto deadline = std::chrono::steady_clock::now() +
            std::chrono::duration_cast<std::chrono::steady_clock::duration>(
                std::chrono::duration<double>(bufferSeconds + 0.25));
        std::lock_guard<std::mutex> lock(state->mutex);
        while (!state->stop.load(std::memory_order_relaxed)) {
            UINT32 padding = 0;
            if (FAILED(state->client->GetCurrentPadding(&padding)) || padding == 0) break;
            if (std::chrono::steady_clock::now() >= deadline) break;
            Sleep(10);
        }
    } catch (...) {
    }
}

void versailles_win_audio_output_stop(void* handle) {
    try {
        auto* state = static_cast<AudioOutputState*>(handle);
        if (!state) return;
        state->stop.store(true, std::memory_order_relaxed);
        std::lock_guard<std::mutex> lock(state->mutex);
        if (state->client) {
            state->client->Stop();
            state->client->Reset();
        }
    } catch (...) {
    }
}

void versailles_win_audio_output_close(void* handle) {
    try {
        auto* state = static_cast<AudioOutputState*>(handle);
        if (!state) return;
        versailles_win_audio_output_stop(state);
        {
            std::lock_guard<std::mutex> lock(state->mutex);
            state->render.reset();
            state->client.reset();
        }
        if (state->mixWfx) {
            CoTaskMemFree(state->mixWfx);
            state->mixWfx = nullptr;
        }
        if (state->didInitCOM) CoUninitialize();
        delete state;
    } catch (...) {
    }
}

} // extern "C"

// ----------------------------------------------------------------- SAPI ----

namespace {

std::wstring utf8ToWide(const char* text) {
    if (!text || !*text) return std::wstring();
    const int len = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
    if (len <= 0) return std::wstring();
    std::wstring out(static_cast<size_t>(len), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text, -1, out.data(), len);
    out.resize(static_cast<size_t>(len - 1));
    return out;
}

// SAPI stores semicolon-separated hexadecimal LANGIDs in Attributes/Language.
// Match the actual language attribute, not an ambiguous fragment of the token ID.
constexpr bool sapiLanguageMatches(const wchar_t* list, unsigned wanted) {
    if (!list || wanted == 0) return false;
    while (*list) {
        while (*list == L' ' || *list == L'\t') ++list;
        unsigned value = 0, digits = 0;
        for (; *list; ++list) {
            const wchar_t c = *list;
            int hex = c >= L'0' && c <= L'9' ? c - L'0'
                    : c >= L'A' && c <= L'F' ? c - L'A' + 10
                    : c >= L'a' && c <= L'f' ? c - L'a' + 10 : -1;
            if (hex < 0) break;
            if (digits < 4) value = value * 16u + static_cast<unsigned>(hex);
            ++digits;
        }
        while (*list == L' ' || *list == L'\t') ++list;
        if (digits >= 1 && digits <= 4 && (!*list || *list == L';') && value == wanted) return true;
        while (*list && *list != L';') ++list;
        if (*list) ++list;
    }
    return false;
}
static_assert(sapiLanguageMatches(L"409; 0816 ;416", 0x0816));
static_assert(!sapiLanguageMatches(L"0416", 0x0816)); // pt-BR is not pt-PT
static_assert(!sapiLanguageMatches(L"1816;0816invalid;00816", 0x0816));

bool voiceSupportsLanguage(ISpObjectToken* token, LANGID language) {
    ComPtr<ISpDataKey> attributes;
    if (!token || FAILED(token->OpenKey(L"Attributes", attributes.out())) || !attributes) return false;
    LPWSTR languages = nullptr;
    if (FAILED(attributes->GetStringValue(L"Language", &languages)) || !languages) return false;
    const bool match = sapiLanguageMatches(languages, language);
    CoTaskMemFree(languages);
    return match;
}

// The local PT-PT selector does not treat the mere presence of Portuguese
// among multilingual attributes as proof of the selected accent. Require an
// unambiguous single 0816 language, not 0416 or a mixed locale token.
constexpr bool sapiPortugalOnly(const wchar_t* list) {
    if (!list) return false;
    for (const wchar_t* p = list; *p; ++p) if (*p == L';') return false;
    return sapiLanguageMatches(list, 0x0816);
}
static_assert(sapiPortugalOnly(L"0816"));
static_assert(sapiPortugalOnly(L" 816 "));
static_assert(!sapiPortugalOnly(L"0416"));
static_assert(!sapiPortugalOnly(L"0816;0416"));

std::string checkedVoiceUTF8(const wchar_t* input, size_t maxBytes) {
    if (!input || !*input) return {};
    const int needed = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, input, -1,
                                           nullptr, 0, nullptr, nullptr);
    if (needed < 2 || static_cast<size_t>(needed - 1) > maxBytes) return {};
    std::string value(static_cast<size_t>(needed), '\0');
    if (!WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, input, -1,
                             value.data(), needed, nullptr, nullptr)) return {};
    value.pop_back();
    return value;
}

std::wstring tokenID(ISpObjectToken* token) {
    if (!token) return {};
    LPWSTR raw = nullptr;
    if (FAILED(token->GetId(&raw)) || !raw) return {};
    std::wstring id(raw);
    CoTaskMemFree(raw);
    return id;
}

bool portugalSystemVoice(ISpObjectToken* token, const std::wstring& id) {
    // Limit this choice to machine-installed Microsoft desktop SAPI voices;
    // don't enumerate a OneCore registry workaround, arbitrary COM providers
    // or user-defined/cloud tokens. Metadata is NOT a binary-signature check.
    constexpr wchar_t prefix[] = L"HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Speech\\Voices\\Tokens\\";
    constexpr int prefixLength = static_cast<int>(sizeof(prefix)/sizeof(prefix[0]) - 1);
    if (id.size() <= static_cast<size_t>(prefixLength) ||
        CompareStringOrdinal(id.c_str(), prefixLength, prefix, prefixLength, TRUE) != CSTR_EQUAL) return false;
    ComPtr<ISpDataKey> attributes;
    if (!token || FAILED(token->OpenKey(L"Attributes", attributes.out())) || !attributes) return false;
    LPWSTR language = nullptr, vendor = nullptr;
    if (FAILED(attributes->GetStringValue(L"Language", &language)) || !language) return false;
    const bool portugal = sapiPortugalOnly(language);
    CoTaskMemFree(language);
    if (!portugal || FAILED(attributes->GetStringValue(L"Vendor", &vendor)) || !vendor) return false;
    const bool microsoft =
        CompareStringOrdinal(vendor, -1, L"Microsoft", -1, TRUE) == CSTR_EQUAL ||
        CompareStringOrdinal(vendor, -1, L"Microsoft Corporation", -1, TRUE) == CSTR_EQUAL;
    CoTaskMemFree(vendor);
    return microsoft;
}

bool voiceTokens(ComPtr<IEnumSpObjectTokens>& tokens, ULONG& count) {
    ComPtr<ISpObjectTokenCategory> category;
    return SUCCEEDED(CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr, CLSCTX_INPROC_SERVER,
        IID_ISpObjectTokenCategory, ppv(category))) && category &&
        SUCCEEDED(category->SetId(SPCAT_VOICES, FALSE)) &&
        SUCCEEDED(category->EnumTokens(nullptr, nullptr, tokens.out())) && tokens &&
        SUCCEEDED(tokens->GetCount(&count)) && count <= 4096;
}

struct VoiceCOM {
    const HRESULT status = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    bool usable() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
    ~VoiceCOM() { if (SUCCEEDED(status)) CoUninitialize(); }
};

// Extracts a contiguous byte span from a GetData VARIANT (SAFEARRAY of
// bytes or BSTR).
bool variantBytes(const VARIANT& var, const uint8_t*& data, size_t& size) {
    data = nullptr;
    size = 0;
    if (var.vt == (VT_ARRAY | VT_UI1) && var.parray) {
        SAFEARRAY* sa = var.parray;
        LONG lbound = 0, ubound = -1;
        if (FAILED(SafeArrayGetLBound(sa, 1, &lbound)) ||
            FAILED(SafeArrayGetUBound(sa, 1, &ubound))) {
            return false;
        }
        const size_t count = static_cast<size_t>(ubound - lbound + 1);
        if (count == 0) return false;
        void* pv = nullptr;
        if (FAILED(SafeArrayAccessData(sa, &pv)) || !pv) return false;
        data = static_cast<const uint8_t*>(pv) + static_cast<size_t>(lbound);
        size = count;
        SafeArrayUnaccessData(sa);
        return true;
    }
    if (var.vt == VT_BSTR && var.bstrVal) {
        data = reinterpret_cast<const uint8_t*>(var.bstrVal);
        size = static_cast<size_t>(SysStringByteLen(var.bstrVal));
        return size > 0;
    }
    return false;
}

} // namespace

extern "C" {

int lumiere_win_sapi_portugal_voices(lumiere_win_voice_callback callback, void* context) {
    if (!callback) return -1;
    VoiceCOM com;
    if (!com.usable()) return -1;
    try {
        ComPtr<IEnumSpObjectTokens> tokens;
        ULONG count = 0;
        if (!voiceTokens(tokens, count)) return -1;
        int emitted = 0;
        for (ULONG i = 0; i < count; ++i) {
            ComPtr<ISpObjectToken> token;
            if (FAILED(tokens->Item(i, token.out())) || !token) continue;
            const auto id = tokenID(token.get());
            if (!portugalSystemVoice(token.get(), id)) continue;
            const auto utf8ID = checkedVoiceUTF8(id.c_str(), 2048);
            if (utf8ID.empty()) continue;
            LPWSTR name = nullptr;
            if (FAILED(token->GetStringValue(nullptr, &name)) || !name) continue;
            const auto utf8Name = checkedVoiceUTF8(name, 512);
            CoTaskMemFree(name);
            if (utf8Name.empty()) continue;
            if (emitted == 256) return -1;
            callback(utf8ID.c_str(), utf8Name.c_str(), context);
            ++emitted;
        }
        return emitted;
    } catch (...) { return -1; }
}

int versailles_win_sapi_synthesize(
    const char* text_utf8, const char* locale_utf8,
    int16_t** out_samples, size_t* out_sample_count, int* out_sample_rate) {
    return lumiere_win_sapi_synthesize_voice(text_utf8, locale_utf8, nullptr,
        out_samples, out_sample_count, out_sample_rate);
}

int lumiere_win_sapi_synthesize_voice(
    const char* text_utf8,
    const char* locale_utf8,
    const char* token_id_utf8,
    int16_t** out_samples,
    size_t* out_sample_count,
    int* out_sample_rate) {
    try {
        if (!text_utf8 || !*text_utf8 || !out_samples || !out_sample_count || !out_sample_rate) return 1;
        *out_samples = nullptr;
        *out_sample_count = 0;
        *out_sample_rate = 0;
        VoiceCOM com;
        if (!com.usable()) return 2;
        int result = 2;

        ComPtr<ISpVoice> voice;
        ComPtr<ISpStream> memStream;
        ComPtr<ISpeechMemoryStream> memAuto;
        ComPtr<ISpeechAudioFormat> format;
        ComPtr<ISpStreamFormat> streamFormat;
        WAVEFORMATEX* wfx = nullptr;
        VARIANT data{};
        VariantInit(&data);
        const uint8_t* pcmBytes = nullptr;
        size_t pcmSize = 0;
        BSTR spoken = nullptr;

        if (FAILED(CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_ISpVoice, ppv(voice))) || !voice) goto done;
        if (FAILED(CoCreateInstance(CLSID_SpMemoryStream, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_ISpStream, ppv(memStream))) || !memStream) goto done;
        if (FAILED(memStream->QueryInterface(IID_ISpeechMemoryStream, ppv(memAuto))) || !memAuto) goto done;
        if (FAILED(memAuto->get_Format(format.out())) || !format) goto done;
        if (FAILED(format->put_Type(SAFT24kHz16BitMono))) goto done;
        if (FAILED(memAuto->putref_Format(format.get()))) goto done;

        // A requested token is exact and never falls back to another.
        // For PT-PT even automatic selection is restricted to the same
        // locally enumerated Microsoft system voices as the selector.
        {
            const bool explicitToken = token_id_utf8 && *token_id_utf8;
            if (explicitToken && std::strlen(token_id_utf8) > 2048) { result = 3; goto done; }
            const auto requested = explicitToken ? utf8ToWide(token_id_utf8) : std::wstring{};
            std::wstring name = locale_utf8 && *locale_utf8 ? utf8ToWide(locale_utf8) : std::wstring{};
            for (auto& ch : name) if (ch == L'_') ch = L'-';
            const bool portugal = CompareStringOrdinal(name.c_str(), -1, L"pt-PT", -1, TRUE) == CSTR_EQUAL;
            const LCID localeId = name.empty() ? 0 : LocaleNameToLCID(name.c_str(), 0);
            const LANGID language = LANGIDFROMLCID(localeId);
            bool selected = false;
            ComPtr<IEnumSpObjectTokens> tokens;
            ULONG count = 0;
            if ((portugal || explicitToken || localeId) && voiceTokens(tokens, count)) {
                for (ULONG i = 0; i < count; ++i) {
                    ComPtr<ISpObjectToken> token;
                    if (FAILED(tokens->Item(i, token.out())) || !token) continue;
                    const auto id = tokenID(token.get());
                    if (explicitToken && (requested.empty() || id != requested)) continue;
                    if (portugal ? !portugalSystemVoice(token.get(), id)
                                 : (!localeId || !voiceSupportsLanguage(token.get(), language))) continue;
                    if (id.empty() || FAILED(voice->SetVoice(token.get()))) continue;
                    ComPtr<ISpObjectToken> actual;
                    if (FAILED(voice->GetVoice(actual.out())) || tokenID(actual.get()) != id) {
                        // Never speak if selection was redirected to another token.
                        result = 3; goto done;
                    }
                    selected = true;
                    break;
                }
            }
            if ((portugal || explicitToken) && !selected) { result = 3; goto done; }
        }

        if (FAILED(voice->SetOutput(memStream.get(), TRUE))) goto done;

        {
            const std::wstring wide = utf8ToWide(text_utf8);
            if (wide.empty()) goto done;
            spoken = SysAllocStringLen(wide.c_str(), static_cast<UINT>(wide.size()));
            if (!spoken) goto done;
            if (FAILED(voice->Speak(spoken, SPF_IS_NOT_XML, nullptr))) goto done;
        }

        if (FAILED(memAuto->GetData(&data))) goto done;
        if (!variantBytes(data, pcmBytes, pcmSize) || pcmSize == 0) goto done;

        if (SUCCEEDED(memStream->QueryInterface(IID_ISpStreamFormat, ppv(streamFormat))) && streamFormat) {
            GUID formatId{};
            streamFormat->GetFormat(&formatId, &wfx);
        }
        if (!wfx) goto done;
        {
            const int channels = wfx->nChannels > 0 ? wfx->nChannels : 1;
            const int rate = wfx->nSamplesPerSec;
            const size_t frames = pcmSize / static_cast<size_t>(wfx->nBlockAlign > 0 ? wfx->nBlockAlign : channels * 2);
            if (rate <= 0 || frames == 0) goto done;

            std::vector<int16_t> pcm(frames * static_cast<size_t>(channels));
            if (wfx->wFormatTag == WAVE_FORMAT_IEEE_FLOAT && wfx->wBitsPerSample == 32) {
                const float* src = reinterpret_cast<const float*>(pcmBytes);
                for (size_t i = 0; i < pcm.size(); ++i) pcm[i] = floatToPcm16(src[i]);
            } else if (wfx->wFormatTag == WAVE_FORMAT_PCM && wfx->wBitsPerSample == 16) {
                const size_t count = std::min(pcm.size(), pcmSize / 2);
                std::memcpy(pcm.data(), pcmBytes, count * 2);
                pcm.resize(count);
            } else {
                goto done;
            }
            if (pcm.empty()) goto done;

            int16_t* copy = static_cast<int16_t*>(std::malloc(pcm.size() * sizeof(int16_t)));
            if (!copy) goto done;
            std::memcpy(copy, pcm.data(), pcm.size() * sizeof(int16_t));
            *out_samples = copy;
            *out_sample_count = pcm.size();
            *out_sample_rate = rate;
            result = 0;
        }

done:
        if (wfx) CoTaskMemFree(wfx);
        if (spoken) SysFreeString(spoken);
        VariantClear(&data);
        format.reset();
        streamFormat.reset();
        memAuto.reset();
        memStream.reset();
        voice.reset();

        return result;
    } catch (...) {
        return 2;
    }
}

} // extern "C"
