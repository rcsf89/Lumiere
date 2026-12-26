#pragma once
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <memory>
#include <new>
#include <utility>

// A local-only, serialized reducer; no hook, device, file, log, clock or sender.
// Input proof, epoch, the monotonic timer and dispatch serialization must come
// from the *same* trusted UI owner. No source downstream may infer hardware.
namespace lumiere {
class HoldToTalk final {
public:
    using Tick = std::uint64_t; // monotonic milliseconds
    using Token = std::uint64_t;
    static constexpr Tick maxHoldMS = 10000;
    static constexpr std::size_t maxSamples = 160000; // ten seconds, mono 16 kHz S16
    struct Context {
        bool enabled = false;    // opt-in only
        bool admitted = false;   // focus, foreground, session, Stop, confirmation
        std::uint64_t epoch = 0; // changes on revocation, never infer from focus alone
    };
    struct Key {
        bool designated = false; // exact local control, never a printable/global chord
        bool hardware = false;
        bool unmodified = false; // no Ctrl/Shift/Alt, AltGr, IME or Windows key
        bool repeat = false;
    };

    HoldToTalk() = default;
    HoldToTalk(const HoldToTalk&) = delete;
    HoldToTalk& operator=(const HoldToTalk&) = delete;

    Token down(Context c, Key key, Tick now) noexcept {
        if (phase_ == Phase::holding) maintain(c, now);
        if (phase_ != Phase::idle || !c.enabled || !c.admitted || !key.designated ||
            !key.hardware || !key.unmodified || key.repeat ||
            token_ == (std::numeric_limits<Token>::max)()) return 0;
        std::unique_ptr<Buffer> b(new (std::nothrow) Buffer);
        if (!b) return 0;
        buffer_ = std::move(b);
        epoch_ = c.epoch;
        began_ = last_ = now;
        phase_ = Phase::holding;
        return ++token_;
    }

    // Owned input queue must copy *only here*; stale hardware/capture callbacks
    // are ignored. Overflow fails closed, never submits a silently truncated clip.
    bool append(Token token, Context c, Tick now, const std::int16_t* pcm,
                std::size_t samples) noexcept {
        if (phase_ != Phase::holding || token != token_ || !maintain(c, now)) return false;
        if (!pcm || !samples || samples > maxSamples - buffer_->used) {
            cancel(); return false;
        }
        std::memcpy(buffer_->pcm + buffer_->used, pcm, samples * sizeof(*pcm));
        buffer_->used += samples;
        return true;
    }

    // Owner must drive this even with no key/audio events (stuck key). Once lost,
    // a later unlock/refocus may never submit the old clip.
    bool maintain(Context c, Tick now) noexcept {
        if (phase_ != Phase::holding) return false;
        if (!c.enabled || !c.admitted || c.epoch != epoch_ || now < last_ ||
            now - began_ >= maxHoldMS) {
            cancel(); return false;
        }
        last_ = now;
        return true;
    }
    void cancel() noexcept {
        if (phase_ == Phase::holding) {
            buffer_.reset();
            phase_ = Phase::awaitingUp;
        }
    }

    // A genuine matching up rearms the control after cancellation. A borrowed
    // buffer is available only in the synchronous commit callback; it owns no
    // transport. The consumer must recheck its admission at actual use. Cancel
    // does not retract anything a consumer already accepted on a prior up.
    template<class Commit>
    bool up(Token token, Context c, Key key, Tick now, Commit&& commit) {
        if (!token || token != token_ || phase_ == Phase::idle || phase_ == Phase::delivering ||
            !key.designated) return false;
        if (!key.hardware || key.repeat) { cancel(); return false; }
        if (phase_ == Phase::holding) maintain(c, now);
        if (phase_ != Phase::holding || !key.unmodified || !buffer_->used) {
            buffer_.reset(); phase_ = Phase::idle; return false;
        }
        // A reentrant consumer must not allocate another clip while this
        // buffer is borrowed; unwind safely even if a test consumer throws.
        phase_ = Phase::delivering;
        struct Rearm { Phase& phase; ~Rearm() { phase = Phase::idle; } } rearm{phase_};
        auto completed = std::move(buffer_);
        commit(token, epoch_, static_cast<const std::int16_t*>(completed->pcm), completed->used);
        return true;
    }
private:
    struct Buffer {
        std::int16_t pcm[maxSamples];
        std::size_t used = 0;
        ~Buffer() {
            volatile std::int16_t* region = pcm;
            for (std::size_t i = 0; i < used; ++i) region[i] = 0;
        }
    };
    enum class Phase { idle, holding, awaitingUp, delivering };
    Phase phase_ = Phase::idle;
    std::unique_ptr<Buffer> buffer_;
    Token token_ = 0;
    std::uint64_t epoch_ = 0;
    Tick began_ = 0, last_ = 0;
};
} // namespace lumiere
