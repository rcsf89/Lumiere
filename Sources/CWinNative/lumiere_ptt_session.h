#pragma once
#include "lumiere_hold_to_talk.h"
#include <algorithm>
#include <functional>
#include <mutex>
#include <string>
#include <vector>

// Single physical press. No HWND, microphone, disk, IPC or provider here.
// The worker and UI share only this job. A cancelled job can never be rearmed.
namespace lumiere {
// We consume only the focused native control's Space messages. Match scan
// code and extended bit on its physical first-down and up; never infer up
// from GetAsyncKeyState, timer, focus loss or an accessibility Invoke.
class PttKeyPair final {
    unsigned code_=0;
public:
    bool down(std::uintptr_t bits,bool hardware,bool unmodified) {
        const auto code=static_cast<unsigned>((bits>>16)&0x1ff);
        if (!hardware || !unmodified || (bits&(3ULL<<30)) || !(code&0xff) || code_) return false;
        code_=code; return true;
    }
    bool up(std::uintptr_t bits,bool hardware,bool unmodified) {
        const auto prior=code_; code_=0;
        return hardware && unmodified && prior && prior==((bits>>16)&0x1ff) &&
            (bits&(3ULL<<30))==(3ULL<<30);
    }
    void cancel() noexcept { code_=0; }
};
class PttSession final {
public:
    using Tick = HoldToTalk::Tick;
    using Key = HoldToTalk::Key;
    enum class State { held, released, decoding, draft, cancelled };
    using Witness = std::function<bool()>;
    static bool modelQualified(int id) noexcept {
        // Empty by design: no provisioned engine/model has completed the local
        // PT-PT and physical press/release acceptance matrix for this product.
        // Never reinterpret a compiled engine, locale setting or model ID as approval.
        (void)id; return false;
    }
    PttSession(std::uint64_t epoch, Key key, Tick now, Witness witness)
        : epoch_(epoch), began_(now), witness_(std::move(witness)) {
        token_=hold_.down(context(),key,now);
        if (!token_) phase_=State::cancelled;
    }
    PttSession(const PttSession&)=delete;
    ~PttSession() { cancel(); }
    void cancel() noexcept { std::lock_guard<std::mutex> l(lock_); discard(); }
    bool live(Tick now) {
        std::lock_guard<std::mutex> l(lock_);
        if (phase_!=State::held) return false;
        if (hold_.maintain(context(),now)) return true;
        discard(); return false;
    }
    bool packet(Tick now,const std::int16_t* p,std::size_t n) {
        std::lock_guard<std::mutex> l(lock_);
        if (phase_!=State::held) return false;
        if (hold_.append(token_,context(),now,p,n)) return true;
        discard(); return false;
    }
    bool release(Key key,Tick now) {
        std::lock_guard<std::mutex> l(lock_);
        if (phase_!=State::held) return false;
        try {
            if (hold_.up(token_,context(),key,now,[this](auto,auto,const auto* p,auto n) {
                sealed_.assign(p,p+n);
            })) { phase_=State::released; return true; }
        } catch (...) {}
        discard(); return false;
    }
    // Never call a slow decoder under the mutex: Stop, lock and loss of focus
    // promptly clear the UI-owned data even if a native model is still returning.
    template<class Decode>
    void decode(Decode&& fn) {
        WipedSamples input;
        { std::lock_guard<std::mutex> l(lock_);
          if (phase_!=State::released || !witness_()) { discard(); return; }
          phase_=State::decoding; input.samples.swap(sealed_); }
        std::string result;
        try { result=fn(input.samples.data(),input.samples.size()); } catch (...) {}
        std::lock_guard<std::mutex> l(lock_);
        if (phase_==State::decoding && witness_() && !result.empty() && result.size()<=16384 &&
            result.find('\0')==std::string::npos) {
            draft_.swap(result); phase_=State::draft;
        } else discard();
        wipe(result);
    }
    bool takeDraft(std::string& out) {
        std::lock_guard<std::mutex> l(lock_);
        if (phase_!=State::draft) return false;
        if (!witness_()) { discard(); return false; }
        out.swap(draft_); discard(); return true;
    }
    State state() const { std::lock_guard<std::mutex> l(lock_); return phase_; }
    Tick began() const noexcept { return began_; }
    std::uint64_t epoch() const noexcept { return epoch_; }
    template<class T> static void wipe(T& v) noexcept {
        if (!v.empty()) { volatile typename T::value_type* p=&v[0]; for(std::size_t i=0;i<v.size();++i) p[i]=0; }
        v.clear();
    }
private:
    struct WipedSamples { std::vector<std::int16_t> samples; ~WipedSamples(){wipe(samples);} };
    HoldToTalk::Context context() const { return {true,witness_ && witness_(),epoch_}; }
    void discard() noexcept { phase_=State::cancelled; hold_.cancel(); wipe(sealed_); wipe(draft_); }
    mutable std::mutex lock_;
    const std::uint64_t epoch_;
    const Tick began_;
    Witness witness_;
    HoldToTalk hold_;
    HoldToTalk::Token token_=0;
    State phase_=State::held;
    std::vector<std::int16_t> sealed_;
    std::string draft_;
};
} // namespace lumiere
