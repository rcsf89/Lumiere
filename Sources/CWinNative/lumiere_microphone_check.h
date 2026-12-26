// Internal C++ contract. The meter owns no user data or UI handle.
#pragma once
#include <atomic>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <utility>
#include <chrono>
#include <memory>
#include <string>
#include <vector>

enum class MicSelection { disabled, systemCommunications, exact };
inline MicSelection classifyMicSelection(const std::string& id) {
    return id.empty() ? MicSelection::disabled :
           id=="@default" ? MicSelection::systemCommunications : MicSelection::exact;
}
template<class Default,class Exact>
bool resolveMicrophoneChoice(const std::string& id, Default&& system, Exact&& exact) {
    switch(classifyMicSelection(id)) {
    case MicSelection::disabled: return false;
    case MicSelection::systemCommunications: return system();
    case MicSelection::exact: return exact(id); // never try the default after a failed exact lookup
    }
    return false;
}
// Input from the existing 16 kHz, mono, signed PCM16 reader. Only the
// scalar leaves this function. Do not retain, log or forward the span.
inline int microphonePacketLevel(const unsigned char* bytes, unsigned frames, bool silent) {
    if (!frames || frames>16000 || (!bytes && !silent)) return -1;
    double sum=0;
    if (!silent) for(unsigned i=0;i<frames;++i) {
        int16_t sample; std::memcpy(&sample,bytes+i*sizeof(sample),sizeof(sample));
        sum+=double(sample)*sample;
    }
    return static_cast<int>(std::lround(10000*std::sqrt(sum/frames)/32768.0));
}
// Fail closed for non-gesture approvals (including parent WM_COMMAND,
// BM_CLICK and unknown/injected sources). A pointer press is one-shot,
// bound to the exact eligibility generation, and cleared on loss of focus.
struct MicrophoneGesture {
    unsigned long long armed=0;
    void clear() { armed=0; }
    void down(unsigned long long epoch,bool hardware,bool ready) {
        armed=hardware && ready && (epoch&1) ? epoch : 0;
    }
    bool up(unsigned long long epoch,bool hardware,bool ready) {
        const auto old=armed; clear();
        return old && old==epoch && hardware && ready;
    }
    static bool key(unsigned long long epoch,bool hardware,bool ready,bool repeated,bool modified) {
        return (epoch&1) && hardware && ready && !repeated && !modified;
    }
};

// Native shell boundary. These action IDs correspond to the existing C UI
// callback contract: Stop, invoke/hotkey, text, voice, open settings,
// onboarding, quit, save, provider test, dismiss invoke, training and catalog.
// Opening any such surface supersedes a diagnostic, even before Swift runs.
inline bool microphoneActionInvalidates(int action,bool sessionUnavailable) {
    return action==1 || (action>=4 && action<=14) || (action==16 && sessionUnavailable);
}

struct MicrophoneCheckGate {
    // Even epochs deny. A transition loses every earlier grant, even if the UI
    // thread never ran between revocation and the next eligible session.
    std::atomic<unsigned long long> epoch{0};
    // Cancel a live test and any in-flight gesture without changing session
    // eligibility; a later independently verified gesture may still start.
    void invalidate() { epoch.fetch_add(2); }
    void allow(bool value) {
        auto n = epoch.load();
        while (bool(n & 1) != value && !epoch.compare_exchange_weak(n, n + 1)) {}
    }
};

struct MicrophoneMeter {
    using Clock = std::chrono::steady_clock;
    const std::shared_ptr<MicrophoneCheckGate> gate;
    const unsigned long long ticket;
    const Clock::time_point deadline;
    std::atomic<bool> stop{false}, finished{false}, failed{false};
    // -1 means no valid packet, not silence. Value is relative RMS, never dB SPL.
    std::atomic<int> latest{-1}, peak{-1};
    MicrophoneMeter(std::shared_ptr<MicrophoneCheckGate> g, Clock::time_point now,unsigned long long grant)
        : gate(std::move(g)), ticket(grant), deadline(now + std::chrono::seconds(5)) {}
    bool allowed(Clock::time_point now) const {
        return !stop.load() && (ticket & 1) && gate->epoch.load() == ticket && now < deadline;
    }
    void level(int relative) {
        latest.store(relative);
        if (relative > peak.load()) peak.store(relative); // single capture writer
    }
};
struct MicrophoneEndpointChoice { std::string id; std::wstring name; };
std::vector<MicrophoneEndpointChoice> lumiereCaptureEndpoints(); // metadata only
std::shared_ptr<MicrophoneMeter> lumiereStartMicrophoneMeter(std::shared_ptr<MicrophoneCheckGate>, const std::string&, unsigned long long grant);
