// Shell and Core Audio questions with one-shot answers: shortcut targets, the
// default browser, who is playing sound, and the volume of the output in use.

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "lumiere_win_native.h"
#include "com_ptr.h"

#include <windows.h>
#include <objbase.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <mmdeviceapi.h>
#include <audiopolicy.h>
#include <endpointvolume.h>
#include <wtsapi32.h>

#include <cmath>
#include <cstdlib>
#include <cstring>
#include <string>

namespace {

const GUID kClsidMMDeviceEnumerator = {
    0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}
};
// PKEY_AudioEndpoint_FormFactor; no import lib on this toolchain defines it.
const PROPERTYKEY kFormFactor = {
    {0x1DA5D803, 0xD492, 0x4EDD, {0x8C, 0x23, 0xE0, 0xC0, 0xFF, 0xEE, 0x7F, 0x0E}}, 0
};

// Balanced per call: these run on whatever thread asks.
struct ThreadCOM {
    const bool owned = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
    ~ThreadCOM() { if (owned) CoUninitialize(); }
};

char* utf8Copy(const wchar_t* text) {
    if (!text || !*text) return nullptr;
    const int needed = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
    if (needed <= 1) return nullptr;
    char* copy = static_cast<char*>(std::malloc(static_cast<size_t>(needed)));
    if (copy) WideCharToMultiByte(CP_UTF8, 0, text, -1, copy, needed, nullptr, nullptr);
    return copy;
}

std::wstring wide(const char* text) {
    if (!text) return L"";
    const int needed = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
    if (needed <= 1) return L"";
    std::wstring out(static_cast<size_t>(needed), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text, -1, out.data(), needed);
    out.resize(static_cast<size_t>(needed - 1));
    return out;
}

bool enumerator(ComPtr<IMMDeviceEnumerator>& out) {
    return SUCCEEDED(CoCreateInstance(kClsidMMDeviceEnumerator, nullptr, CLSCTX_ALL,
                                      __uuidof(IMMDeviceEnumerator), ppv(out))) && out;
}

bool endpointVolume(const char* deviceId, ComPtr<IAudioEndpointVolume>& volume) {
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDevice> device;
    DWORD state = 0;
    return enumerator(devices) && SUCCEEDED(devices->GetDevice(wide(deviceId).c_str(), device.out())) && device
        && SUCCEEDED(device->GetState(&state)) && state == DEVICE_STATE_ACTIVE
        && SUCCEEDED(device->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, ppv(volume))) && volume;
}

// Read session metadata only. Never open an IAudioClient, loopback stream,
// microphone or PCM buffer. An inaccessible active endpoint/session makes
// the enumeration incomplete rather than masquerading as an empty list.
template <class Visitor>
bool runningAudioSessions(EDataFlow flow, Visitor&& visit) {
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDeviceCollection> endpoints;
    UINT count = 0;
    if (!enumerator(devices)
        || FAILED(devices->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, endpoints.out())) || !endpoints
        || FAILED(endpoints->GetCount(&count))) return false;
    for (UINT i = 0; i < count; ++i) {
        ComPtr<IMMDevice> device;
        ComPtr<IAudioSessionManager2> manager;
        ComPtr<IAudioSessionEnumerator> sessions;
        int total = 0;
        if (FAILED(endpoints->Item(i, device.out())) || !device
            || FAILED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr, ppv(manager))) || !manager
            || FAILED(manager->GetSessionEnumerator(sessions.out())) || !sessions
            || FAILED(sessions->GetCount(&total)) || total < 0) return false;
        for (int s = 0; s < total; ++s) {
            ComPtr<IAudioSessionControl> control;
            ComPtr<IAudioSessionControl2> details;
            AudioSessionState state = AudioSessionStateInactive;
            if (FAILED(sessions->GetSession(s, control.out())) || !control
                || FAILED(control->GetState(&state))) return false;
            if (state != AudioSessionStateActive) continue;
            if (FAILED(control->QueryInterface(__uuidof(IAudioSessionControl2), ppv(details))) || !details) return false;
            HRESULT system = details->IsSystemSoundsSession();
            if (system == S_OK) continue;  // Preserve the existing exclusion.
            if (system != S_FALSE) return false;
            DWORD pid = 0;
            // A cross-process session cannot safely be attributed to the PID
            // of its first stream (AUDCLNT_S_NO_SINGLE_PROCESS is success).
            if (details->GetProcessId(&pid) != S_OK || pid == 0) return false;
            if (!visit(device.get(), control.get(), pid)) return false;
        }
    }
    return true;
}

bool validLevel(float value) {
    return std::isfinite(value) && value >= 0.0f && value <= 1.0f;
}

enum PlaybackSample : int32_t { muted = 0, peakPresent = 1, quietSample = 2, unknown = 3 };

PlaybackSample samplePlayback(IMMDevice* device, IAudioSessionControl* session) {
    ComPtr<ISimpleAudioVolume> sessionVolume;
    ComPtr<IAudioEndpointVolume> endpoint;
    BOOL sessionMuted = FALSE, endpointMuted = FALSE;
    float sessionLevel = -1.0f, endpointLevel = -1.0f;
    // A successful session volume query indicates a shared-mode volume
    // control. Do not infer silence for exclusive streams from software mute.
    if (FAILED(session->QueryInterface(__uuidof(ISimpleAudioVolume), ppv(sessionVolume))) || !sessionVolume
        || FAILED(sessionVolume->GetMute(&sessionMuted))
        || FAILED(sessionVolume->GetMasterVolume(&sessionLevel)) || !validLevel(sessionLevel)) return unknown;
    if (sessionMuted || sessionLevel == 0.0f) return muted;

    if (FAILED(device->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, ppv(endpoint))) || !endpoint
        || FAILED(endpoint->GetMute(&endpointMuted))
        || FAILED(endpoint->GetMasterVolumeLevelScalar(&endpointLevel)) || !validLevel(endpointLevel)) return unknown;
    if (endpointMuted) return muted;
    // Endpoint scalar zero is the device-specific minimum in dB, not
    // necessarily zero signal; only explicit mute proves this output silent.
    if (endpointLevel == 0.0f) return unknown;

    // Not all sessions expose the meter through QueryInterface. Availability
    // and a valid positive peak are evidence; zero is only the preceding
    // metering period, never proof that an active unmuted stream is silent.
    ComPtr<IAudioMeterInformation> meter;
    float peak = -1.0f;
    if (FAILED(session->QueryInterface(__uuidof(IAudioMeterInformation), ppv(meter))) || !meter
        || FAILED(meter->GetPeakValue(&peak)) || !validLevel(peak)) return unknown;
    return peak > 0.0f ? peakPresent : quietSample;
}

} // namespace

extern "C" {

char* lumiere_win_shortcut_target(const char* path_utf8) {
    ThreadCOM com;
    ComPtr<IShellLinkW> link;
    ComPtr<IPersistFile> file;
    if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, __uuidof(IShellLinkW), ppv(link))) || !link
        || FAILED(link->QueryInterface(__uuidof(IPersistFile), ppv(file))) || !file
        || FAILED(file->Load(wide(path_utf8).c_str(), STGM_READ))) return nullptr;
    wchar_t arguments[INFOTIPSIZE] = {};
    // What it opens is more than the program: the shortcut stays the way to open it.
    if (FAILED(link->GetArguments(arguments, INFOTIPSIZE)) || arguments[0]) return nullptr;
    wchar_t target[MAX_PATH * 4] = {};
    if (link->GetPath(target, ARRAYSIZE(target), nullptr, 0) != S_OK) return nullptr;
    return utf8Copy(target);
}

char* lumiere_win_default_browser(void) {
    wchar_t path[MAX_PATH * 4] = {};
    DWORD size = ARRAYSIZE(path);
    if (FAILED(AssocQueryStringW(ASSOCF_IS_PROTOCOL, ASSOCSTR_EXECUTABLE, L"https", L"open", path, &size))) return nullptr;
    return utf8Copy(path);
}

int lumiere_win_audio_processes(int capturing, uint32_t* pids, int capacity) {
    ThreadCOM com;
    if (!pids || capacity <= 0) return -1;
    int found = 0;
    const bool complete = runningAudioSessions(capturing ? eCapture : eRender,
        [&](IMMDevice*, IAudioSessionControl*, DWORD pid) {
            if (found >= capacity) return false;
            pids[found++] = pid;
            return true;
        });
    return complete ? found : -1;
}

int lumiere_win_render_samples(uint32_t* pids, int32_t* states, int capacity) {
    ThreadCOM com;
    if (!pids || !states || capacity <= 0) return -1;
    int found = 0;
    const bool complete = runningAudioSessions(eRender,
        [&](IMMDevice* device, IAudioSessionControl* session, DWORD pid) {
            if (found >= capacity) return false;
            pids[found] = pid;
            // Skip the assistant's own outputs without even sampling them.
            states[found] = pid == GetCurrentProcessId() ? muted : samplePlayback(device, session);
            ++found;
            return true;
        });
    return complete ? found : -1;
}

char* lumiere_win_output_to_lower(void) {
    ThreadCOM com;
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDevice> device;
    ComPtr<IPropertyStore> properties;
    if (!enumerator(devices) || FAILED(devices->GetDefaultAudioEndpoint(eRender, eConsole, device.out())) || !device) return nullptr;
    if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, properties.out())) && properties) {
        PROPVARIANT form;
        PropVariantInit(&form);
        const bool worn = SUCCEEDED(properties->GetValue(kFormFactor, &form)) && form.vt == VT_UI4
            && (form.ulVal == Headphones || form.ulVal == Headset || form.ulVal == Handset);
        PropVariantClear(&form);
        if (worn) return nullptr;
    }
    ComPtr<IAudioEndpointVolume> volume;
    BOOL muted = FALSE;
    if (FAILED(device->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, ppv(volume))) || !volume
        || FAILED(volume->GetMute(&muted)) || muted) return nullptr;
    LPWSTR id = nullptr;
    if (FAILED(device->GetId(&id))) return nullptr;
    char* copy = utf8Copy(id);
    CoTaskMemFree(id);
    return copy;
}

float lumiere_win_output_volume(const char* device_id_utf8) {
    ThreadCOM com;
    ComPtr<IAudioEndpointVolume> volume;
    float level = -1;
    if (!endpointVolume(device_id_utf8, volume) || FAILED(volume->GetMasterVolumeLevelScalar(&level))) return -1;
    return level;
}

int lumiere_win_set_output_volume(const char* device_id_utf8, float level) {
    ThreadCOM com;
    ComPtr<IAudioEndpointVolume> volume;
    return level >= 0 && level <= 1 && endpointVolume(device_id_utf8, volume)
        && SUCCEEDED(volume->SetMasterVolumeLevelScalar(level, nullptr)) ? 1 : 0;
}

int lumiere_win_session_connect_state(void) {
    DWORD sessionId = 0;
    if (!ProcessIdToSessionId(GetCurrentProcessId(), &sessionId)) return -1;
    LPWSTR buffer = nullptr;
    DWORD bytes = 0;
    if (!WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, sessionId, WTSConnectState,
                                     &buffer, &bytes)
        || !buffer || bytes < sizeof(WTS_CONNECTSTATE_CLASS)) {
        if (buffer) WTSFreeMemory(buffer);
        return -1;
    }
    const WTS_CONNECTSTATE_CLASS state =
        *reinterpret_cast<const WTS_CONNECTSTATE_CLASS*>(buffer);
    WTSFreeMemory(buffer);
    switch (state) {
    case WTSActive: return 0;
    case WTSConnected:
    case WTSConnectQuery:
    case WTSShadow:
    case WTSDisconnected:
    case WTSIdle:
    case WTSListen:
    case WTSReset:
    case WTSDown:
    case WTSInit:
        return 1;
    default:
        return -1;
    }
}

// Use borrowed handles only: never open, switch to or request rights on a secure desktop.
int lumiere_win_interactive_desktop(void) {
    DWORD sessionId = 0;
    if (!ProcessIdToSessionId(GetCurrentProcessId(), &sessionId)) return 0;
    LPWSTR buffer = nullptr;
    DWORD size = 0;
    if (!WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, sessionId, WTSSessionInfoEx,
                                     &buffer, &size) || !buffer || size < sizeof(WTSINFOEXW)) {
        if (buffer) WTSFreeMemory(buffer);
        return 0;
    }
    const auto* info = reinterpret_cast<const WTSINFOEXW*>(buffer);
    const bool live = info->Level == 1
        && info->Data.WTSInfoExLevel1.SessionId == sessionId
        && info->Data.WTSInfoExLevel1.SessionState == WTSActive
        && info->Data.WTSInfoExLevel1.SessionFlags == WTS_SESSIONSTATE_UNLOCK;
    WTSFreeMemory(buffer);
    if (!live) return 0;

    const auto named = [](HANDLE object, const wchar_t* expected) {
        wchar_t name[32] = {};
        DWORD used = 0;
        return object && GetUserObjectInformationW(object, UOI_NAME, name, sizeof(name), &used)
            && used >= sizeof(wchar_t) && used <= sizeof(name) && used % sizeof(wchar_t) == 0
            && name[used / sizeof(wchar_t) - 1] == L'\0' && lstrcmpiW(name, expected) == 0;
    };
    HDESK desktop = GetThreadDesktop(GetCurrentThreadId());
    if (!named(GetProcessWindowStation(), L"WinSta0") || !named(desktop, L"Default")) return 0;
    BOOL receivesInput = FALSE;
    DWORD used = 0;
    return GetUserObjectInformationW(desktop, UOI_IO, &receivesInput, sizeof(receivesInput), &used)
        && used == sizeof(receivesInput) && receivesInput != FALSE ? 1 : 0;
}

} // extern "C"
