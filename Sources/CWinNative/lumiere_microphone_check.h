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
// A press covers exactly this view, selection and eligibility epoch; native
// window handles alone can be reused after a close and reopen.
struct MicrophoneGrant {
    unsigned long long epoch=0;
    std::uintptr_t window=0, button=0, combo=0;
    std::string endpoint;
    bool same(const MicrophoneGrant& other) const {
        return epoch==other.epoch && window==other.window && button==other.button &&
            combo==other.combo && endpoint==other.endpoint;
    }
};

// Fail closed for non-gesture approvals (including parent WM_COMMAND,
// BM_CLICK and unknown/injected sources). A pointer press is one-shot.
struct MicrophoneGesture {
    MicrophoneGrant armed;
    void clear() { armed={}; }
    void down(const MicrophoneGrant& grant,bool hardware,bool ready) {
        clear();
        if (hardware && ready && (grant.epoch&1)) armed=grant;
    }
    bool up(const MicrophoneGrant& grant,bool hardware,bool ready) {
        const auto old=std::move(armed); clear();
        return old.epoch && old.same(grant) && hardware && ready;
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
    // Even epochs deny. Saturation is terminal (no wrapping and no reuse).
    static constexpr unsigned long long terminalEpoch=~0ULL-1;
    static constexpr unsigned terminalCount=~0U;
    std::atomic<unsigned long long> epoch{0};
    std::atomic<unsigned> actions{0};

    void invalidate() {
        auto n=epoch.load();
        while (n!=terminalEpoch && !epoch.compare_exchange_weak(n,n>=terminalEpoch-2 ? terminalEpoch : n+2)) {}
    }
    void allow(bool value) {
        auto n=epoch.load();
        while (n!=terminalEpoch && bool(n&1)!=value && !epoch.compare_exchange_weak(n,n+1)) {}
    }
    bool permits(unsigned long long grant) const {
        return (grant&1) && actions.load()==0 && epoch.load()==grant && actions.load()==0;
    }
    // A native callback holds a temporary lease across its synchronous
    // dispatch. Swift retains another from real admission through teardown.
    // A stale true eligibility publication cannot bypass either lease.
    void beginAction() {
        auto n=actions.load();
        while(n!=terminalCount && !actions.compare_exchange_weak(n,n+1)) {}
        invalidate();
    }
    void endAction() {
        // Retire old tickets before reopening eligibility; imbalance fails
        // closed rather than wrapping the counter into a permissive state.
        invalidate();
        auto n=actions.load();
        while(n!=terminalCount && !actions.compare_exchange_weak(n,n ? n-1 : terminalCount)) {}
    }
};
class MicrophoneActionFence {
    std::shared_ptr<MicrophoneCheckGate> gate_;
public:
    explicit MicrophoneActionFence(std::shared_ptr<MicrophoneCheckGate> gate):gate_(std::move(gate)) {
        if (gate_) gate_->beginAction();
    }
    ~MicrophoneActionFence() { if (gate_) gate_->endAction(); }
    MicrophoneActionFence(const MicrophoneActionFence&)=delete;
    MicrophoneActionFence& operator=(const MicrophoneActionFence&)=delete;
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
        return !stop.load() && gate->permits(ticket) && now < deadline;
    }
    void level(int relative) {
        latest.store(relative);
        if (relative > peak.load()) peak.store(relative); // single capture writer
    }
};
struct MicrophoneEndpointChoice { std::string id; std::wstring name; };
std::vector<MicrophoneEndpointChoice> lumiereCaptureEndpoints(); // metadata only
std::shared_ptr<MicrophoneMeter> lumiereStartMicrophoneMeter(std::shared_ptr<MicrophoneCheckGate>, const std::string&, unsigned long long grant);