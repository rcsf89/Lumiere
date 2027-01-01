#pragma once
#include <cstddef>
#include <cstdint>

namespace lumiere {
/// One already-authorized regular capture, owned only by its native capture
/// thread. Tracks delivery of validated, released nonempty packets, never RMS
/// or audio contents. It cannot open/reopen devices or create another session.
class CapturePacketProgress final {
public:
    using Tick = std::uint64_t; // monotonic elapsed milliseconds
    static constexpr Tick noPacketTimeoutMS = 5000;

    explicit constexpr CapturePacketProgress(Tick started) noexcept
        : lastDelivered_(started), lastObserved_(started) {}

    // Subtract only after monotonicity is checked. Neither an overflowed
    // absolute deadline nor a backward clock can resurrect a stale capture.
    constexpr bool live(Tick now) noexcept {
        if (expired_ || now < lastObserved_ || now - lastDelivered_ >= noPacketTimeoutMS) {
            expired_ = true;
            return false;
        }
        lastObserved_ = now;
        return true;
    }

    // Call only after native packet validity checks and successful ReleaseBuffer,
    // immediately before delivering to the same live callback. Valid digital
    // silence is progress; an empty poll or zero-frame packet is not.
    constexpr bool markDelivery(Tick now, std::size_t frames) noexcept {
        if (!live(now) || frames == 0) return false;
        lastDelivered_ = now;
        return true;
    }

private:
    Tick lastDelivered_, lastObserved_;
    bool expired_ = false;
};
} // namespace lumiere
