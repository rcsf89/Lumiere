// UI-thread only, no Win32 or I/O dependencies. A native Settings reply may
// arrive after a Swift await or during a nested Win32 message dispatch.
#pragma once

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
