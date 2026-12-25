// Local Windows Runtime TTS, independent of desktop SAPI. AllVoices only
// exposes Microsoft-signed voices installed on this machine. Never request
// a default voice, SSML, microphone access, an installer, or a network API.
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "lumiere_win_native.h"
#include <windows.h>
#include <roapi.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.SpeechSynthesis.h>
#include <winrt/Windows.Storage.Streams.h>
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "windowsapp.lib")

namespace {
using namespace winrt;
using namespace winrt::Windows::Media::SpeechSynthesis;
using namespace winrt::Windows::Storage::Streams;

struct Apartment {
    HRESULT hr = RoInitialize(RO_INIT_MULTITHREADED);
    ~Apartment() { if (SUCCEEDED(hr)) RoUninitialize(); }
};

bool isPortugal(const VoiceInformation& v) {
    auto lang = v.Language();
    return lang.size() == 5 && CompareStringOrdinal(lang.c_str(), 5, L"pt-PT", 5, TRUE) == CSTR_EQUAL;
}

std::string checked(const hstring& h, size_t maxBytes) {
    if (h.empty() || h.size() > maxBytes) return {};
    for (auto c : h) if (c < 32 || (c >= 127 && c <= 159)) return {};
    auto u = to_string(h);
    return u.size() <= maxBytes ? u : std::string{};
}

std::string taggedID(const VoiceInformation& v) {
    auto id = checked(v.Id(), 2042);
    return id.empty() ? std::string{} : "winrt:" + id;
}

using SpeechClock = std::chrono::steady_clock;

// One polling budget per utterance, not one fresh budget for every read.
// WinRT cancellation is a request, not a guarantee of driver termination.
int speechStopReason(SpeechClock::time_point deadline, lumiere_win_speech_cancelled cancelled, void* context) {
    if (cancelled && cancelled(context)) return 4;
    return SpeechClock::now() >= deadline ? 2 : 0;
}

template <typename Op>
auto resultOf(const Op& op, SpeechClock::time_point deadline, lumiere_win_speech_cancelled cancelled, void* context) {
    using winrt::Windows::Foundation::AsyncStatus;
    for (;;) {
        const int reason = speechStopReason(deadline, cancelled, context);
        if (reason) {
            // The async operation may have raced to completion. A failed
            // Cancel must not erase the user's cancellation or timeout.
            try { op.Cancel(); } catch (...) {}
            if (reason == 4) throw hresult_canceled();
            throw hresult_error(HRESULT_FROM_WIN32(ERROR_TIMEOUT));
        }
        if (op.Status() != AsyncStatus::Started) return op.GetResults();
        std::this_thread::sleep_for(std::chrono::milliseconds(30));
    }
}

uint16_t le16(const uint8_t* b) {
    return uint16_t(b[0]) | (uint16_t(b[1]) << 8);
}
uint32_t le32(const uint8_t* b) {
    return uint32_t(le16(b)) | (uint32_t(le16(b + 2)) << 16);
}

// SpeechSynthesisStream contains a RIFF/WAVE file, possibly with metadata
// before or after its data. Extract validated PCM only; no guessed offsets.
bool wavePCM(const std::vector<uint8_t>& b, int16_t** samples, size_t* count, int* rate) {
    if (b.size() < 12 || std::memcmp(b.data(), "RIFF", 4) ||
        std::memcmp(b.data() + 8, "WAVE", 4)) return false;
    const uint64_t end = uint64_t(le32(b.data() + 4)) + 8;
    if (end < 12 || end > b.size()) return false;
    const uint8_t* data = nullptr; size_t bytes = 0;
    uint32_t hz = 0; uint16_t channels = 0;
    for (size_t i = 12; i < end;) {
        if (end - i < 8) return false;
        const auto* tag = b.data() + i;
        const size_t n = le32(tag + 4);
        const size_t step = n + (n & 1);
        i += 8;
        if (n > end - i || step > end - i) return false;
        const auto* p = b.data() + i;
        if (!std::memcmp(tag, "fmt ", 4)) {
            if (hz || n < 16 || le16(p) != 1 || le16(p + 14) != 16) return false;
            channels = le16(p + 2); hz = le32(p + 4);
            if ((channels != 1 && channels != 2) || hz < 8000 || hz > 96000 ||
                le16(p + 12) != 2 * channels || le32(p + 8) != hz * 2 * channels) return false;
        } else if (!std::memcmp(tag, "data", 4)) {
            if (data || !n) return false;
            data = p; bytes = n;
        }
        i += step;
    }
    if (!data || !hz || bytes % (2 * channels)) return false;
    const auto frames = bytes / (2 * channels);
    auto* out = static_cast<int16_t*>(std::malloc(frames * sizeof(int16_t)));
    if (!out) return false;
    for (size_t i = 0; i < frames; ++i) {
        int32_t sum = 0;
        for (size_t c = 0; c < channels; ++c) {
            int16_t v;
            std::memcpy(&v, data + 2 * (i * channels + c), 2);
            sum += v;
        }
        out[i] = static_cast<int16_t>(sum / channels);
    }
    *samples = out; *count = frames; *rate = static_cast<int>(hz);
    return true;
}
}

extern "C" int lumiere_win_onecore_portugal_voices(lumiere_win_voice_callback cb, void* context) {
    if (!cb) return -1;
    try {
        Apartment apartment;
        if (FAILED(apartment.hr)) return -1;
        auto voices = SpeechSynthesizer::AllVoices();
        if (voices.Size() > 4096) return -1;
        int n = 0;
        for (const auto& voice : voices) {
            if (!isPortugal(voice)) continue;
            auto id = taggedID(voice), name = checked(voice.DisplayName(), 512);
            if (id.empty() || name.empty()) continue;
            if (n == 256) return -1;
            cb(id.c_str(), name.c_str(), context);
            ++n;
        }
        return n;
    } catch (...) { return -1; }
}

extern "C" int lumiere_win_onecore_portugal_synthesize(const char* text, const char* requested,
    lumiere_win_speech_cancelled cancelled, void* context,
    int16_t** samples, size_t* count, int* rate) {
    if (!text || !*text || !samples || !count || !rate) return 1;
    *samples = nullptr; *count = 0; *rate = 0;
    try {
        Apartment apartment;
        if (FAILED(apartment.hr)) return 2;
        auto voices = SpeechSynthesizer::AllVoices();
        if (voices.Size() > 4096) return 2;
        VoiceInformation selected{nullptr};
        std::string selectedID;
        const bool automatic = !requested || !*requested;
        for (const auto& voice : voices) {
            if (!isPortugal(voice)) continue;
            auto id = taggedID(voice);
            if (id.empty() || (!automatic && id != requested)) continue;
            // Stable choice regardless of catalogue enumeration order.
            if (!selected || id < selectedID) { selected = voice; selectedID = id; }
        }
        if (!selected) return 3;
        SpeechSynthesizer synth;
        synth.Voice(selected);
        auto actual = synth.Voice();
        if (!isPortugal(actual) || taggedID(actual) != selectedID) return 3;
        if (cancelled && cancelled(context)) return 4;
        const auto deadline = SpeechClock::now() + std::chrono::seconds(45);
        auto stream = resultOf(synth.SynthesizeTextToStreamAsync(to_hstring(text)), deadline, cancelled, context);
        if (const int reason = speechStopReason(deadline, cancelled, context)) return reason;
        const uint64_t size = stream.Size();
        if (!size || size > 32u * 1024u * 1024u) return 2;
        DataReader reader(stream.GetInputStreamAt(0));
        std::vector<uint8_t> data(static_cast<size_t>(size));
        size_t used = 0;
        while (used < size) {
            if (const int reason = speechStopReason(deadline, cancelled, context)) return reason;
            const auto part = static_cast<uint32_t>((std::min)(size - used, uint64_t{64 * 1024}));
            const uint32_t got = resultOf(reader.LoadAsync(part), deadline, cancelled, context);
            if (!got || got > part) return 2;
            reader.ReadBytes(array_view<uint8_t>(data.data() + used, data.data() + used + got));
            used += got;
        }
        if (const int reason = speechStopReason(deadline, cancelled, context)) return reason;
        if (!wavePCM(data, samples, count, rate)) return 2;
        if (const int reason = speechStopReason(deadline, cancelled, context)) {
            std::free(*samples);
            *samples = nullptr; *count = 0; *rate = 0;
            return reason;
        }
        return 0;
    } catch (const winrt::hresult_canceled&) { return 4; }
      catch (...) { return 2; }
}
