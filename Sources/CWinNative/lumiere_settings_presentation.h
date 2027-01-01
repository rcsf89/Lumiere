// UI-thread only, no Win32 or I/O dependencies. A native Settings reply may
// arrive after a Swift await or during a nested Win32 message dispatch.
#pragma once
#include <cstdint>

class SettingsPresentationTicket {
public:
    using ID = unsigned long long;
    constexpr ID generation() const { return generation_; }

    // Retire both the pending reply and an in-progress presentation. A
    // monotonic, non-reused generation also invalidates a nested tray menu.
    constexpr void cancel() {
        phase_ = Phase::idle;
        if (generation_ != ~0ULL) ++generation_;
    }

    constexpr ID issue(bool sessionAvailable) {
        cancel();
        if (!sessionAvailable || generation_ == ~0ULL) return 0;
        phase_ = Phase::pending;
        return generation_;
    }

    constexpr bool take(ID request, bool sessionAvailable) {
        if (!sessionAvailable || !request || request != generation_ || phase_ != Phase::pending) return false;
        phase_ = Phase::presenting;
        return true;
    }

    constexpr bool owns(ID request, bool sessionAvailable) const {
        return sessionAvailable && request && request == generation_ && phase_ == Phase::presenting;
    }

private:
    enum class Phase { idle, pending, presenting };
    ID generation_ = 0;
    Phase phase_ = Phase::idle;
};

// Read-only connection-test status belongs to one draft/window generation.
// Its nonce is independent of Settings opening and Go catalogue request IDs.
class SettingsConnectionReceipt {
public:
    using ID = unsigned long long;
    constexpr void cancel() { pending_ = 0; window_ = 0; presentation_ = 0; }
    constexpr ID issue(std::uintptr_t window, ID presentation, bool available) {
        cancel();
        if (!available || !window || !presentation || issued_ == ~0ULL) return 0;
        pending_ = ++issued_; window_ = window; presentation_ = presentation;
        return pending_;
    }
    constexpr bool owns(ID request, std::uintptr_t window, ID presentation, bool available) const {
        return available && request && request == pending_ && window == window_ && presentation == presentation_;
    }
    constexpr bool accept(ID request, std::uintptr_t window, ID presentation, bool available) {
        if (!owns(request,window,presentation,available)) return false;
        cancel(); return true;
    }
private:
    ID issued_=0, pending_=0, presentation_=0;
    std::uintptr_t window_=0;
};

// A full Save can first report a cancelled connection test, then exactly one
// terminal outcome. This lease owns only a line of text, never a data write.
// A provisional reply cannot consume the terminal slot or revive a spent ID.
class SettingsSaveReceipt {
public:
    using ID=SettingsConnectionReceipt::ID;
    constexpr void cancel() { owner_.cancel(); provisionalSeen_=false; }
    constexpr ID issue(std::uintptr_t window,ID generation,bool available) {
        provisionalSeen_=false; return owner_.issue(window,generation,available);
    }
    constexpr bool accept(ID id,std::uintptr_t window,ID generation,bool available,bool terminal) {
        if (terminal) return owner_.accept(id,window,generation,available);
        if (provisionalSeen_ || !owner_.owns(id,window,generation,available)) return false;
        provisionalSeen_=true; return true;
    }
private:
    SettingsConnectionReceipt owner_{};
    bool provisionalSeen_=false;
};
