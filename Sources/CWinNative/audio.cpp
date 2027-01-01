// WASAPI capture/render + SAPI speech synthesis.
//
// Threading model:
//  - input: a dedicated capture thread owns the IAudioClient; stop() sets
//    an atomic flag, detaches callbacks and waits briefly for the worker.
//    A late driver return keeps its native state alive but no Swift context.
//  - output: a dedicated apartment owns all WASAPI interfaces. An atomic
//    stop flag interrupts a write or drain before the owner resets it.
//  - SAPI: synchronous Speak() into a SpMemoryStream; PCM is copied out.

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "lumiere_win_native.h"
#include "com_ptr.h"
#include "lumiere_render_lane.h"
#include <memory>
#include "lumiere_microphone_check.h"
#include "lumiere_ptt_capture.h"
#include "lumiere_capture_progress.h"
#include <propsys.h>

#include <windows.h>
#include <objbase.h>
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <ksmedia.h>
#include <sapi.h>

#include <algorithm>
#include <atomic>
#include <limits>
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

// Only balance COM initialisations owned by this scope. RPC_E_CHANGED_MODE
// means that a caller already owns another usable apartment (often UI STA).
class AudioApartment {
    const HRESULT init = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
public:
    bool usable() const { return SUCCEEDED(init) || init == RPC_E_CHANGED_MODE; }
    ~AudioApartment() { if (SUCCEEDED(init)) CoUninitialize(); }
};

bool microphoneEndpoint(ComPtr<IMMDevice>& device) {
    ComPtr<IMMDeviceEnumerator> enumerator;
    return createDeviceEnumerator(enumerator) &&
        ((SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture, eCommunications, device.out())) && device) ||
         (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, device.out())) && device));
}

std::wstring checkedEndpointWide(const char* id) {
    if (!id || !*id || std::strlen(id)>2048) return {};
    const int size=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,id,-1,nullptr,0);
    if (size<2) return {};
    std::wstring wide(size,wchar_t{});
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,id,-1,wide.data(),size)) return {};
    wide.pop_back(); return wide;
}

bool selectedMicrophone(ComPtr<IMMDevice>& device, const std::string& id) {
    if (id.empty()) return false;
    ComPtr<IMMDeviceEnumerator> enumerator;
    if (!createDeviceEnumerator(enumerator)) return false;
    return resolveMicrophoneChoice(id,[&] {
        return SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture,eCommunications,device.out())) && device;
    },[&](const std::string& requested) {
        auto exact=checkedEndpointWide(requested.c_str());
        if (exact.empty() || FAILED(enumerator->GetDevice(exact.c_str(),device.out())) || !device) return false;
        DWORD state=0; ComPtr<IMMEndpoint> endpoint; EDataFlow flow=eAll;
        LPWSTR actual=nullptr;
        if (FAILED(device->GetState(&state)) || state!=DEVICE_STATE_ACTIVE ||
            FAILED(device->QueryInterface(__uuidof(IMMEndpoint),ppv(endpoint))) || !endpoint ||
            FAILED(endpoint->GetDataFlow(&flow)) || flow!=eCapture ||
            FAILED(device->GetId(&actual)) || !actual) return false;
        const bool match=exact==actual;
        CoTaskMemFree(actual);
        return match;
    });
}

// Held until *actual* worker/COM teardown, including a tardy driver. The
// normal input and diagnostic cannot open concurrently even during revocation.
std::atomic_flag captureOwner=ATOMIC_FLAG_INIT;
struct CaptureLease {
    const bool acquired=!captureOwner.test_and_set();
    ~CaptureLease() { if (acquired) captureOwner.clear(); }
};

// The Windows shared-mode engine keeps resampler state across packets.
// Rounding and independently interpolating each chunk duplicated seams.
template<class Allowed>
HRESULT openPcmClient(IMMDevice* device, int rate, int channels, ComPtr<IAudioClient>& client, Allowed allowed) {
    if (!device || rate < 8000 || rate > 192000 || channels < 1 || channels > 8) return E_INVALIDARG;
    WAVEFORMATEXTENSIBLE fmt{};
    auto& w = fmt.Format;
    w.wFormatTag = channels <= 2 ? WAVE_FORMAT_PCM : WAVE_FORMAT_EXTENSIBLE;
    w.nChannels = static_cast<WORD>(channels);
    w.nSamplesPerSec = static_cast<DWORD>(rate);
    w.wBitsPerSample = 16;
    w.nBlockAlign = static_cast<WORD>(channels * sizeof(int16_t));
    w.nAvgBytesPerSec = w.nBlockAlign * w.nSamplesPerSec;
    if (channels > 2) {
        // Canonical Windows layouts, in mask order (front, LFE, back, side).
        constexpr DWORD masks[] = {0, 0, 0, 0x7, 0x33, 0x37, 0x3f, 0x70f, 0x63f};
        w.cbSize = static_cast<WORD>(sizeof(fmt) - sizeof(w));
        fmt.Samples.wValidBitsPerSample = 16;
        fmt.dwChannelMask = masks[channels];
        fmt.SubFormat = KSDATAFORMAT_SUBTYPE_PCM;
    }
    const HRESULT hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, ppv(client));
    if (FAILED(hr) || !client) return FAILED(hr) ? hr : E_NOINTERFACE;
    if (!allowed()) return HRESULT_FROM_WIN32(ERROR_CANCELLED);
    return client->Initialize(AUDCLNT_SHAREMODE_SHARED,
        AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
        2'000'000, 0, &w, nullptr); // 200 ms, REFERENCE_TIME units.
}

HRESULT openPcmClient(IMMDevice* device, int rate, int channels, ComPtr<IAudioClient>& client) {
    return openPcmClient(device,rate,channels,client,[] { return true; });
}

float rmsLevel(const std::vector<int16_t>& samples) {
    double sum = 0;
    for (const int16_t v : samples) sum += static_cast<double>(v) * v;
    return samples.empty() ? 0.0f : static_cast<float>(std::sqrt(sum / samples.size()) / 32768.0);
}

// ---------------------------------------------------------------- input ----

// A flagged gap between packets is not valid contiguous speech. The very
// first packet has no predecessor. SILENT is the sole permission to ignore
// a missing/undefined data pointer. TIMESTAMP_ERROR alone is harmless here:
// the capture bridge does not use either device timestamp.
constexpr bool capturePacketInvalid(bool previousPacket, bool hasData, DWORD flags) {
    return (previousPacket && (flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)) ||
        (!hasData && !(flags & AUDCLNT_BUFFERFLAGS_SILENT));
}
static_assert(!capturePacketInvalid(false, true, AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY));
static_assert(capturePacketInvalid(true, true, AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY));
static_assert(capturePacketInvalid(true, false, AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY | AUDCLNT_BUFFERFLAGS_SILENT));
static_assert(!capturePacketInvalid(true, false, AUDCLNT_BUFFERFLAGS_SILENT));
static_assert(!capturePacketInvalid(true, true, 0));
static_assert(capturePacketInvalid(false, false, 0));
static_assert(!capturePacketInvalid(true, true, AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR));

struct AudioInputState {
    std::atomic<bool> stop{false};
    std::atomic<unsigned> owners{1}; // caller and, after launch, worker
    std::mutex callbackGate;
    HANDLE thread = nullptr;  // closed by the caller
    HANDLE startup = nullptr; // worker may signal this after stop has returned
    std::atomic<bool> ready{false};
    std::string endpointID;
    int targetRate = 0;
    int targetChannels = 0;
    lumiere_win_audio_chunk_callback onChunk = nullptr;
    lumiere_win_audio_error_callback onError = nullptr;
    void* context = nullptr;
    void release() {
        if (owners.fetch_sub(1, std::memory_order_acq_rel) == 1) {
            if (startup) CloseHandle(startup);
            delete this;
        }
    }
    void fail(int32_t code, const char* message) {
        std::lock_guard<std::mutex> gate(callbackGate);
        if (!stop.load(std::memory_order_acquire) && onError) onError(code, message, context);
    }
};

void captureOnOwner(AudioInputState& state) {
    CaptureLease lease;
    if (!lease.acquired) return state.fail(12, "audio input: capture busy");
    AudioApartment apartment;
    ComPtr<IMMDevice> device;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioCaptureClient> capture;
    if (!apartment.usable() || !selectedMicrophone(device,state.endpointID)) return state.fail(1, "audio input: no capture endpoint");
    if (FAILED(openPcmClient(device.get(), state.targetRate, state.targetChannels, client)))
        return state.fail(5, "audio input: IAudioClient::Initialize failed");
    if (FAILED(client->GetService(__uuidof(IAudioCaptureClient), ppv(capture))) || !capture)
        return state.fail(6, "audio input: IAudioCaptureClient unavailable");
    if (state.stop.load(std::memory_order_acquire)) return;
    if (FAILED(client->Start())) return state.fail(7, "audio input: IAudioClient::Start failed");
    // Start the no-packet allowance only after this authorized native Start,
    // before advertising readiness. No extra thread, endpoint or retry.
    lumiere::CapturePacketProgress progress(GetTickCount64());
    state.ready.store(true, std::memory_order_release);
    SetEvent(state.startup);

    std::vector<int16_t> pcm;
    bool previousPacket = false;
    while (!state.stop.load(std::memory_order_acquire)) {
        if (!progress.live(GetTickCount64())) {
            state.fail(11, "audio input: capture packet progress deadline"); break;
        }
        BYTE* data = nullptr;
        UINT32 frames = 0;
        DWORD flags = 0;
        const HRESULT hr = capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr);
        if (FAILED(hr)) { state.fail(8, "audio input: GetBuffer failed"); break; }
        if (hr == AUDCLNT_S_BUFFER_EMPTY) { Sleep(5); continue; }
        // A driver or scheduler may return after the allowance expired.
        // Never copy or forward a newly returned stale packet; release it unread.
        if (!progress.live(GetTickCount64())) {
            if (FAILED(capture->ReleaseBuffer(0))) state.fail(9, "audio input: ReleaseBuffer failed");
            else state.fail(11, "audio input: capture packet progress deadline");
            break;
        }
        if (frames == 0) {
            if (FAILED(capture->ReleaseBuffer(0))) { state.fail(9, "audio input: ReleaseBuffer failed"); break; }
            Sleep(5);
            continue;
        }
        if (capturePacketInvalid(previousPacket, data != nullptr, flags)) {
            // We consumed none of this packet. Release it and end this
            // capture instead of splicing a mis-timed fragment into speech.
            if (FAILED(capture->ReleaseBuffer(0))) state.fail(9, "audio input: ReleaseBuffer failed");
            else state.fail(11, "audio input: packet continuity or contents invalid");
            break;
        }
        // Never allow an invalid size to escape the worker or reach Swift.
        const size_t channels = static_cast<size_t>(state.targetChannels);
        if (frames > static_cast<UINT32>(state.targetRate) || frames > pcm.max_size() / channels) {
            capture->ReleaseBuffer(frames);
            state.fail(10, "audio input: invalid packet size"); break;
        }
        pcm.resize(static_cast<size_t>(frames) * channels);
        if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT)) std::memcpy(pcm.data(), data, pcm.size() * sizeof(int16_t));
        else std::fill(pcm.begin(), pcm.end(), 0);
        // Release the WASAPI packet before AEC, stream delivery, or client callbacks.
        if (FAILED(capture->ReleaseBuffer(frames))) { state.fail(9, "audio input: ReleaseBuffer failed"); break; }
        previousPacket = true;
        const float rms = rmsLevel(pcm);
        bool lateDelivery = false;
        {
            std::lock_guard<std::mutex> gate(state.callbackGate);
            if (!state.stop.load(std::memory_order_acquire)) {
                // The packet was nonempty, validated and released successfully,
                // including a real SILENT packet. Only this delivery renews the allowance.
                if (progress.markDelivery(GetTickCount64(), frames))
                    state.onChunk(pcm.data(), pcm.size(), rms, state.targetRate, state.targetChannels, state.context);
                else lateDelivery = true;
            }
        }
        // fail() takes the same callback gate; never call it under that gate.
        if (lateDelivery) { state.fail(11, "audio input: capture packet progress deadline"); break; }
    }
    client->Stop();
}

DWORD WINAPI audioInputThreadProc(LPVOID param) {
    auto* state = static_cast<AudioInputState*>(param);
    try { captureOnOwner(*state); }
    catch (...) { state->fail(10, "audio input: capture interrupted"); }
    SetEvent(state->startup); // release startup waiter even on an early failure
    state->release();
    return 0;
}

// --------------------------------------------------------------- output ----

struct AudioOutputState {
    std::atomic<bool> stop{false};
    std::mutex mutex;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioRenderClient> render;
    UINT32 bufferFrames = 0;
    bool started = false; // Accessed only on the owning render lane.
    bool didInitCOM = false;
    int srcRate = 0;
    int srcChannels = 0;
};

} // namespace

// Enumerate labels and opaque stable identifiers only. No stream is activated.
std::vector<MicrophoneEndpointChoice> lumiereCaptureEndpoints() {
    try {
        AudioApartment apartment; ComPtr<IMMDeviceEnumerator> en; ComPtr<IMMDeviceCollection> devices;
        UINT count=0; std::vector<MicrophoneEndpointChoice> result;
        if (!apartment.usable() || !createDeviceEnumerator(en) ||
            FAILED(en->EnumAudioEndpoints(eCapture,DEVICE_STATE_ACTIVE,devices.out())) || !devices ||
            FAILED(devices->GetCount(&count)) || count>256) return {};
        for(UINT i=0;i<count;++i) {
            ComPtr<IMMDevice> d; ComPtr<IPropertyStore> props; LPWSTR raw=nullptr;
            if (FAILED(devices->Item(i,d.out())) || !d || FAILED(d->GetId(&raw)) || !raw) continue;
            const int size=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,raw,-1,nullptr,0,nullptr,nullptr);
            std::string id;
            if (size>1 && size<=2049) {
                id.resize(size);
                if (WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,raw,-1,id.data(),size,nullptr,nullptr)) id.pop_back();
                else id.clear();
            }
            CoTaskMemFree(raw);
            if (id.empty() || id=="@default" || FAILED(d->OpenPropertyStore(STGM_READ,props.out())) || !props) continue;
            // SDK's PKEY_Device_FriendlyName, private constant: no property-key DLL dependency.
            constexpr PROPERTYKEY friendlyName={{0xa45c254e,0xdf1c,0x4efd,{0x80,0x20,0x67,0xd1,0x46,0xa8,0x50,0xe0}},14};
            PROPVARIANT value{}; std::wstring name;
            if (SUCCEEDED(props->GetValue(friendlyName,&value)) &&
                value.vt==VT_LPWSTR && value.pwszVal && wcsnlen(value.pwszVal,256)<256) name=value.pwszVal;
            PropVariantClear(&value);
            if (!name.empty()) result.push_back({std::move(id),std::move(name)});
        }
        return result;
    } catch (...) { return {}; }
}

// Privacy-specific capture path: never invokes the speech callback, allocates a
// PCM vector, stores a sample, constructs an AudioChunk or names a provider.
static void runMicrophoneMeter(const std::shared_ptr<MicrophoneMeter>& meter, const std::string& id) {
    auto live=[&]{ return meter->allowed(MicrophoneMeter::Clock::now()); };
    CaptureLease lease; AudioApartment apartment; ComPtr<IMMDevice> device;
    ComPtr<IAudioClient> client; ComPtr<IAudioCaptureClient> capture;
    if (!live()) return;
    if (!lease.acquired || !apartment.usable() || !selectedMicrophone(device,id) ||
        FAILED(openPcmClient(device.get(),16000,1,client)) ||
        FAILED(client->GetService(__uuidof(IAudioCaptureClient),ppv(capture))) || !capture) {
        meter->failed=true; return;
    }
    if (!live()) return;
    if (FAILED(client->Start())) { meter->failed=true; return; }
    bool previous=false;
    while(live()) {
        BYTE* data=nullptr; UINT32 frames=0; DWORD flags=0;
        HRESULT hr=capture->GetBuffer(&data,&frames,&flags,nullptr,nullptr);
        if (FAILED(hr)) { meter->failed=true; break; }
        if (hr==AUDCLNT_S_BUFFER_EMPTY) { Sleep(5); continue; }
        if (!frames) {
            if (FAILED(capture->ReleaseBuffer(0))) { meter->failed=true; break; }
            Sleep(5); continue;
        }
        if (!live() || frames>16000 || capturePacketInvalid(previous,data!=nullptr,flags)) {
            capture->ReleaseBuffer(0); meter->failed=true; break;
        }
        const int level=microphonePacketLevel(data,frames,(flags&AUDCLNT_BUFFERFLAGS_SILENT)!=0);
        if (FAILED(capture->ReleaseBuffer(frames))) { meter->failed=true; break; }
        previous=true;
        if (live() && level>=0) meter->level(level);
    }
    client->Stop();
}

std::shared_ptr<MicrophoneMeter> lumiereStartMicrophoneMeter(
    std::shared_ptr<MicrophoneCheckGate> gate, const std::string& id,unsigned long long grant) {
    if (!gate || id.empty()) return {};
    auto meter=std::make_shared<MicrophoneMeter>(gate,MicrophoneMeter::Clock::now(),grant);
    if (!meter->allowed(MicrophoneMeter::Clock::now())) return {};
    try {
        std::thread([meter,id] {
            try { runMicrophoneMeter(meter,id); } catch (...) { meter->failed=true; }
            meter->finished=true;
        }).detach();
        return meter;
    } catch (...) { return {}; }
}

// Distinct local-only lane. Never call regular voice/event callbacks; never
// build a session, write an audio file, or route this PCM to a cloud decoder.
bool lumiereStartPttCapture(const std::shared_ptr<lumiere::PttSession>& job,
                            const std::string& id,int modelID) {
    using Job=lumiere::PttSession;
    if (!job || id.empty() || !Job::modelQualified(modelID) || !lumiere_stt_static_available() ||
        !job->live(GetTickCount64())) return false;
    static std::atomic<bool> inUse{false};
    bool expected=false; if (!inUse.compare_exchange_strong(expected,true)) return false;
    try {
        std::thread([job,id,modelID]{
            struct Done { std::atomic<bool>& flag; ~Done(){flag=false;} } done{inUse};
            try {
                auto live=[&]{ return job->live(GetTickCount64()); };
                auto physicallyHeld=[] { return (GetAsyncKeyState(VK_SPACE)&0x8000)!=0; };
                if (!live() || !physicallyHeld()) { job->cancel(); return; }
                // Validate and prepare exactly the selected local model *before* opening the device.
                std::unique_ptr<void,decltype(&lumiere_stt_static_close)> model(
                    lumiere_stt_static_open(modelID),lumiere_stt_static_close);
                if (!model || !live() || !physicallyHeld()) { job->cancel(); return; }
                {
                    CaptureLease lease; AudioApartment apartment; ComPtr<IMMDevice> device;
                    ComPtr<IAudioClient> client; ComPtr<IAudioCaptureClient> capture;
                    auto held=[&]{ return live() && physicallyHeld(); };
                    if (!lease.acquired || !apartment.usable()) { job->cancel(); return; }
                    const bool entered=lumiere::withHeldPttCapture(held,
                        [&]{ return selectedMicrophone(device,id); },
                        [&]{ return SUCCEEDED(openPcmClient(device.get(),16000,1,client,held)); },
                        [&]{ return SUCCEEDED(client->GetService(__uuidof(IAudioCaptureClient),ppv(capture))) && capture.get(); },
                        [&]{ return SUCCEEDED(client->Start()); }, [&]() noexcept { client->Stop(); },
                        [&]{
                            bool previous=false;
                            while (live() && physicallyHeld()) {
                                BYTE* data=nullptr; UINT32 frames=0; DWORD flags=0;
                                const HRESULT hr=capture->GetBuffer(&data,&frames,&flags,nullptr,nullptr);
                                if (FAILED(hr)) { job->cancel(); break; }
                                if (hr==AUDCLNT_S_BUFFER_EMPTY) { Sleep(4); continue; }
                                bool invalid=frames>16000 || (frames && capturePacketInvalid(previous,data!=nullptr,flags));
                                if (!invalid && frames && live() && physicallyHeld()) {
                                    static const std::int16_t zeros[16000]{};
                                    job->packet(GetTickCount64(),(flags&AUDCLNT_BUFFERFLAGS_SILENT) ?
                                        zeros : reinterpret_cast<const std::int16_t*>(data),frames);
                                }
                                if (FAILED(capture->ReleaseBuffer(frames)) || invalid) { job->cancel(); break; }
                                if (frames) previous=true; else Sleep(4);
                            }
                    });
                    if (!entered) { job->cancel(); return; }
                } // Release capture/device lease before inference, even if the driver returns late.
                // OS key state may advance before the owner's real key-up message. Do
                // not capture more data, and never synthesize an authorising release.
                for (int i=0;i<30 && live();++i) Sleep(4);
                if (job->state()!=Job::State::released) { job->cancel(); return; }
                job->decode([&](const std::int16_t* p,std::size_t n)->std::string {
                    if (std::none_of(p,p+n,[](auto x){ return x>16 || x < -16; })) return {};
                    std::unique_ptr<char,decltype(&lumiere_win_free)> raw(
                        lumiere_stt_static_decode(model.get(),reinterpret_cast<const std::uint8_t*>(p),n*2),
                        lumiere_win_free);
                    if (!raw) return {};
                    const auto len=strnlen_s(raw.get(),16385);
                    std::string out; if (len<=16384) out.assign(raw.get(),len);
                    SecureZeroMemory(raw.get(),len); return out;
                });
            } catch (...) { job->cancel(); }
        }).detach();
        return true;
    } catch (...) { inUse=false; return false; }
}

extern "C" {

void* lumiere_win_audio_input_start(
    const char* endpoint_id,
    int target_sample_rate,
    int target_channels,
    lumiere_win_audio_chunk_callback on_chunk,
    lumiere_win_audio_error_callback on_error,
    void* context) {
    try {
        if (target_sample_rate < 8000 || target_sample_rate > 192000 ||
            target_channels < 1 || target_channels > 8 || !on_chunk) return nullptr;
        if (!endpoint_id || !*endpoint_id || std::strlen(endpoint_id)>2048) return nullptr;
        std::string id(endpoint_id);
        auto* state = new AudioInputState();
        state->endpointID.swap(id);
        state->targetRate = target_sample_rate;
        state->targetChannels = target_channels > 0 ? target_channels : 1;
        state->onChunk = on_chunk;
        state->onError = on_error;
        state->context = context;
        state->startup = CreateEventW(nullptr, TRUE, FALSE, nullptr);
        if (!state->startup) { delete state; return nullptr; }
        state->owners.fetch_add(1, std::memory_order_relaxed);
        state->thread = CreateThread(nullptr, 0, audioInputThreadProc, state, 0, nullptr);
        if (!state->thread) {
            state->release(); // worker never started
            state->release(); // caller
            return nullptr;
        }
        if (WaitForSingleObject(state->startup, 5000) != WAIT_OBJECT_0 ||
            !state->ready.load(std::memory_order_acquire)) {
            lumiere_win_audio_input_stop(state);
            return nullptr;
        }
        return state;
    } catch (...) {
        return nullptr;
    }
}

void lumiere_win_audio_input_stop(void* handle) {
    try {
        auto* state = static_cast<AudioInputState*>(handle);
        if (!state) return;
        state->stop.store(true, std::memory_order_release);
        {
            // All reads of Swift's context are inside this gate. Wait for any
            // in-flight callback, then detach it before waiting on a driver.
            std::lock_guard<std::mutex> gate(state->callbackGate);
            state->onError = nullptr;
            state->onChunk = nullptr;
            state->context = nullptr;
        }
        WaitForSingleObject(state->thread, 1000);
        CloseHandle(state->thread);
        state->release(); // a stuck driver retains only its worker state, never the Swift context
    } catch (...) {
    }
}

int lumiere_win_selected_microphone_available(const char* endpoint_id) {
    try {
        AudioApartment apartment;
        ComPtr<IMMDevice> device;
        return apartment.usable() && endpoint_id && selectedMicrophone(device,endpoint_id) ? 1 : 0;
    } catch (...) { return 0; }
}

int lumiere_win_has_microphone(void) {
    try {
        AudioApartment apartment;
        ComPtr<IMMDevice> device;
        return apartment.usable() && microphoneEndpoint(device) ? 1 : 0;
    } catch (...) {
        return 0;
    }
}

static void* outputOpenOnOwner(int sample_rate, int channels) {
    try {
        if (sample_rate <= 0 || channels <= 0) return nullptr;
        auto* state = new AudioOutputState();
        state->srcRate = sample_rate;
        state->srcChannels = channels;
        const HRESULT comResult = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        if (FAILED(comResult)) { delete state; return nullptr; }
        state->didInitCOM = true;

        ComPtr<IMMDeviceEnumerator> enumerator;
        ComPtr<IMMDevice> device;
        if (!createDeviceEnumerator(enumerator)) goto fail;
        if (FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, device.out())) || !device) goto fail;
        if (FAILED(openPcmClient(device.get(), sample_rate, channels, state->client))) goto fail;
        if (FAILED(state->client->GetService(__uuidof(IAudioRenderClient),
                                             reinterpret_cast<void**>(state->render.out()))) || !state->render) goto fail;
        if (FAILED(state->client->GetBufferSize(&state->bufferFrames)) || state->bufferFrames == 0) goto fail;
        // Leave the render clock stopped until the first nonempty PCM packet is queued.
        return state;

    fail:
        state->render.reset();
        state->client.reset();
        device.reset();
        enumerator.reset();
        if (state->didInitCOM) { CoUninitialize(); state->didInitCOM = false; }
        delete state;
        return nullptr;
    } catch (...) {
        return nullptr;
    }
}

static int outputWriteOnOwner(void* handle, const int16_t* samples, size_t sample_count) {
    try {
        auto* state = static_cast<AudioOutputState*>(handle);
        if (!state || !samples || state->srcChannels <= 0) return -1;
        if (sample_count == 0) return 0;
        const size_t channels = static_cast<size_t>(state->srcChannels);
        if (sample_count % channels != 0 || sample_count > static_cast<size_t>((std::numeric_limits<int>::max)())) return -1;
        const size_t totalFrames = sample_count / channels;
        size_t producedFrames = 0;
        std::lock_guard<std::mutex> lock(state->mutex);
        auto lastWrite = std::chrono::steady_clock::now();
        while (producedFrames < totalFrames && !state->stop.load(std::memory_order_relaxed)) {
            UINT32 padding = 0;
            if (FAILED(state->client->GetCurrentPadding(&padding))) return -1;
            const UINT32 avail = state->bufferFrames > padding ? state->bufferFrames - padding : 0;
            if (avail == 0) {
                if (std::chrono::steady_clock::now() - lastWrite > std::chrono::seconds(3)) return -1;
                Sleep(10);
                continue;
            }
            const size_t chunkFrames = std::min<size_t>(avail, totalFrames - producedFrames);
            BYTE* dest = nullptr;
            if (FAILED(state->render->GetBuffer(static_cast<UINT32>(chunkFrames), &dest)) || !dest) return -1;
            std::memcpy(dest, samples + producedFrames * channels, chunkFrames * channels * sizeof(int16_t));
            if (FAILED(state->render->ReleaseBuffer(static_cast<UINT32>(chunkFrames), 0))) return -1;
            if (!state->started) {
                // WASAPI recommends submitting actual audio before starting the render clock.
                // A failed start must never play this already-queued packet on a later write.
                if (state->stop.load(std::memory_order_relaxed)) return -1;
                if (FAILED(state->client->Start())) {
                    state->stop.store(true, std::memory_order_relaxed);
                    return -1;
                }
                state->started = true;
            }
            producedFrames += chunkFrames;
            lastWrite = std::chrono::steady_clock::now();
        }
        if (state->stop.load(std::memory_order_relaxed) || producedFrames < totalFrames) return -1;
        return static_cast<int>(sample_count);
    } catch (...) {
        return -1;
    }
}

static int outputDrainOnOwner(void* handle) {
    try {
        auto* state = static_cast<AudioOutputState*>(handle);
        if (!state) return -1;
        if (state->stop.load(std::memory_order_relaxed)) return 0;
        if (!state->started) return -1;
        const double bufferSeconds = state->srcRate > 0
            ? static_cast<double>(state->bufferFrames) / state->srcRate
            : 1.0;
        const auto deadline = std::chrono::steady_clock::now() +
            std::chrono::duration_cast<std::chrono::steady_clock::duration>(
                std::chrono::duration<double>(bufferSeconds + 0.25));
        std::lock_guard<std::mutex> lock(state->mutex);
        while (!state->stop.load(std::memory_order_relaxed)) {
            UINT32 padding = 0;
            // A disconnected or reconfigured endpoint can fail here even though
            // every preceding write succeeded. Do not report a drained stream.
            if (FAILED(state->client->GetCurrentPadding(&padding))) return -1;
            if (padding == 0) {
                // Some shared-mode devices still hold the final ~50 ms after
                // padding falls to zero. A stop interrupts this short tail.
                for (int i = 0; i < 8 && !state->stop.load(std::memory_order_relaxed); ++i) Sleep(10);
                if (state->stop.load(std::memory_order_relaxed)) return 0;
                // Check once more after the tail in case the endpoint was unplugged.
                if (FAILED(state->client->GetCurrentPadding(&padding)) || padding != 0) return -1;
                return 1;
            }
            if (std::chrono::steady_clock::now() >= deadline) return -1;
            Sleep(10);
        }
        return 0;
    } catch (...) {
        return -1;
    }
}

static void outputStopOnOwner(void* handle) {
    try {
        auto* state = static_cast<AudioOutputState*>(handle);
        if (!state) return;
        state->stop.store(true, std::memory_order_relaxed);
        std::lock_guard<std::mutex> lock(state->mutex);
        if (state->client) {
            if (state->started) state->client->Stop();
            state->client->Reset(); // Also discard a primed packet if Start failed or was cancelled.
            state->started = false;
        }
    } catch (...) {
    }
}

static void outputCloseOnOwner(void* handle) {
    try {
        auto* state = static_cast<AudioOutputState*>(handle);
        if (!state) return;
        outputStopOnOwner(state);
        {
            std::lock_guard<std::mutex> lock(state->mutex);
            state->render.reset();
            state->client.reset();
        }
        if (state->didInitCOM) CoUninitialize();
        delete state;
    } catch (...) {
    }
}


struct ThreadOwnedOutput {
    LumiereRenderLane lane;
    AudioOutputState* device = nullptr; // fixed between open and close
};

void* lumiere_win_audio_output_open(int sample_rate, int channels) {
    try {
        auto output = std::make_unique<ThreadOwnedOutput>();
        output->device = static_cast<AudioOutputState*>(output->lane.invoke([&]{
            return outputOpenOnOwner(sample_rate, channels);
        }));
        return output->device ? output.release() : nullptr;
    } catch (...) { return nullptr; }
}

int lumiere_win_audio_output_write(void* handle, const int16_t* samples, size_t count) {
    try {
        auto* out = static_cast<ThreadOwnedOutput*>(handle);
        if (!out) return -1;
        return out->lane.invoke([&]{ return outputWriteOnOwner(out->device, samples, count); });
    } catch (...) { return -1; }
}

int lumiere_win_audio_output_drain(void* handle) {
    try {
        auto* out = static_cast<ThreadOwnedOutput*>(handle);
        if (!out) return -1;
        return out->lane.invoke([&]{ return outputDrainOnOwner(out->device); });
    } catch (...) { return -1; }
}

void lumiere_win_audio_output_request_stop(void* handle) {
    auto* out = static_cast<ThreadOwnedOutput*>(handle);
    if (out && out->device) out->device->stop.store(true, std::memory_order_relaxed);
}

void lumiere_win_audio_output_stop(void* handle) {
    try {
        auto* out = static_cast<ThreadOwnedOutput*>(handle);
        if (!out) return;
        // Interrupt an in-flight write/drain before waiting on the lane.
        out->device->stop.store(true, std::memory_order_relaxed);
        out->lane.invoke([&]{ outputStopOnOwner(out->device); });
    } catch (...) {}
}

void lumiere_win_audio_output_close(void* handle) {
    try {
        std::unique_ptr<ThreadOwnedOutput> out(static_cast<ThreadOwnedOutput*>(handle));
        if (!out) return;
        out->device->stop.store(true, std::memory_order_relaxed);
        out->lane.invoke([&]{ outputCloseOnOwner(out->device); });
    } catch (...) {}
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
bool variantBytes(const VARIANT& var, std::vector<uint8_t>& data) {
    constexpr uint64_t maxBytes = 32u * 1024u * 1024u;
    if (var.vt == (VT_ARRAY | VT_UI1) && var.parray) {
        SAFEARRAY* sa = var.parray;
        LONG lo = 0, hi = -1;
        if (SafeArrayGetDim(sa) != 1 || SafeArrayGetElemsize(sa) != 1 ||
            FAILED(SafeArrayGetLBound(sa, 1, &lo)) || FAILED(SafeArrayGetUBound(sa, 1, &hi)) ||
            hi < lo) return false;
        const uint64_t n = static_cast<uint64_t>(static_cast<int64_t>(hi) - lo + 1);
        if (n > maxBytes) return false;
        data.resize(static_cast<size_t>(n)); // allocate before locking
        void* p = nullptr;
        if (FAILED(SafeArrayAccessData(sa, &p))) return false;
        // Already points to the first element, even if the logical index
        // does not start at zero. It is not valid after UnaccessData.
        if (p) std::memcpy(data.data(), p, data.size());
        HRESULT hr = SafeArrayUnaccessData(sa);
        return p && SUCCEEDED(hr);
    }
    if (var.vt == VT_BSTR && var.bstrVal) {
        const auto n = SysStringByteLen(var.bstrVal);
        if (!n || n > maxBytes) return false;
        auto* p = reinterpret_cast<const uint8_t*>(var.bstrVal);
        data.assign(p, p + n);
        return true;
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

int lumiere_win_sapi_synthesize(
    const char* text_utf8, const char* locale_utf8,
    int16_t** out_samples, size_t* out_sample_count, int* out_sample_rate) {
    return lumiere_win_sapi_synthesize_voice(text_utf8, locale_utf8, nullptr,
        out_samples, out_sample_count, out_sample_rate);
}

int lumiere_win_sapi_synthesize_voice(const char* text, const char* locale, const char* token,
    int16_t** samples, size_t* count, int* rate) {
    return lumiere_win_sapi_synthesize_interruptible(text, locale, token, nullptr, nullptr, samples, count, rate);
}

int lumiere_win_sapi_synthesize_interruptible(
    const char* text_utf8,
    const char* locale_utf8,
    const char* token_id_utf8,
    lumiere_win_speech_cancelled cancelled, void* context,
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
        ComPtr<ISpStreamFormat> memStream;
        ComPtr<ISpeechMemoryStream> memAuto;
        ComPtr<ISpeechAudioFormat> format;
        WAVEFORMATEX* wfx = nullptr;
        VARIANT data{};
        VariantInit(&data);
        std::vector<uint8_t> pcm;
        BSTR spoken = nullptr;

        if (FAILED(CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_ISpVoice, ppv(voice))) || !voice) goto done;
        if (FAILED(CoCreateInstance(CLSID_SpMemoryStream, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_ISpStreamFormat, ppv(memStream))) || !memStream) goto done;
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
            if ((portugal || explicitToken || localeId) && !voiceTokens(tokens, count)) goto done;
            if (tokens) {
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

        if (FAILED(voice->SetOutput(memStream.get(), FALSE))) goto done;

        {
            const std::wstring wide = utf8ToWide(text_utf8);
            if (wide.empty()) goto done;
            spoken = SysAllocStringLen(wide.c_str(), static_cast<UINT>(wide.size()));
            if (!spoken) goto done;
            if (cancelled && cancelled(context)) { result = 4; goto done; }
            if (FAILED(voice->Speak(spoken, SPF_ASYNC | SPF_IS_NOT_XML, nullptr))) goto done;
            const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(45);
            for (;;) {
                if (cancelled && cancelled(context)) {
                    voice->Speak(nullptr, SPF_ASYNC | SPF_PURGEBEFORESPEAK, nullptr);
                    result = 4; goto done;
                }
                HRESULT status = voice->WaitUntilDone(40);
                if (status == S_OK) break;
                if (status != S_FALSE || std::chrono::steady_clock::now() >= deadline) {
                    voice->Speak(nullptr, SPF_ASYNC | SPF_PURGEBEFORESPEAK, nullptr);
                    goto done;
                }
            }
        }

        if (FAILED(memAuto->GetData(&data))) goto done;
        if (!variantBytes(data, pcm)) goto done;
        {
            GUID formatId{};
            if (FAILED(memStream->GetFormat(&formatId, &wfx))) goto done;
        }
        if (!wfx) goto done;
        {
            // The Swift renderer consumes mono PCM16. Do not silently label
            // stereo samples, encoded data or truncated frames as mono.
            if (wfx->wFormatTag != WAVE_FORMAT_PCM || wfx->nChannels != 1 ||
                wfx->wBitsPerSample != 16 || wfx->nBlockAlign != 2 ||
                wfx->nSamplesPerSec != 24000 || pcm.empty() || (pcm.size() % 2)) goto done;
            auto* copy = static_cast<int16_t*>(std::malloc(pcm.size()));
            if (!copy) goto done;
            std::memcpy(copy, pcm.data(), pcm.size());
            *out_samples = copy;
            *out_sample_count = pcm.size() / sizeof(int16_t);
            *out_sample_rate = static_cast<int>(wfx->nSamplesPerSec);
            result = 0;
        }

done:
        if (wfx) CoTaskMemFree(wfx);
        if (spoken) SysFreeString(spoken);
        VariantClear(&data);
        format.reset();
        memAuto.reset();
        memStream.reset();
        voice.reset();

        return result;
    } catch (...) {
        return 2;
    }
}

} // extern "C"
