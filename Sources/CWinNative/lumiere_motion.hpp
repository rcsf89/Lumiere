// lumiere_motion.hpp - Native motion system for Lumiere's Win32 overlay.
//
// The UI animation libraries studied for this (Motion, bezier-easing,
// NumberFlow) are React-only, so their principles are ported natively:
// a cubic-bezier easing solver with the same semantics as CSS
// cubic-bezier(), shared easing/duration tokens instead of ad-hoc
// sin/cos phases, and a critically-damped spring for gesture-driven
// values. Platform-independent and header-only, like the other
// lumiere_*.hpp helpers; no Win32 types cross this boundary.
//
// Invariants:
// - Every easing maps [0,1] to [0,1] endpoints exactly and clamps
//   inputs outside that range, so a late/coalesced WM_TIMER tick lands
//   on the final static state instead of overshooting it.
// - Callers must still gate animation on the existing reduced-motion /
//   high-contrast preference (animatePill); this header only shapes
//   values, it never decides whether motion is allowed.
// - Nothing here moves published bounds: easing applies to alpha,
//   radius and internal offsets only.

#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace lumiere_motion {

// A CSS cubic-bezier(x1, y1, x2, y2) easing curve. x1/x2 are clamped to
// [0,1] as CSS requires; y may overshoot for anticipation effects, but
// the shared tokens below stay inside [0,1].
struct CubicBezier {
    double x1, y1, x2, y2;

    // !(x > 0) rather than x < 0 so NaN clamps to 0 instead of
    // slipping through both comparisons, matching clamp01 below.
    constexpr CubicBezier(double x1_, double y1_, double x2_, double y2_) noexcept
        : x1(!(x1_ > 0.0) ? 0.0 : (x1_ > 1.0 ? 1.0 : x1_)), y1(y1_),
          x2(!(x2_ > 0.0) ? 0.0 : (x2_ > 1.0 ? 1.0 : x2_)), y2(y2_) {}

    constexpr double sampleX(double t) const noexcept {
        const double u = 1.0 - t;
        return 3.0 * u * u * t * x1 + 3.0 * u * t * t * x2 + t * t * t;
    }
    constexpr double sampleY(double t) const noexcept {
        const double u = 1.0 - t;
        return 3.0 * u * u * t * y1 + 3.0 * u * t * t * y2 + t * t * t;
    }
    constexpr double sampleDerivativeX(double t) const noexcept {
        const double u = 1.0 - t;
        return 3.0 * u * u * x1 + 6.0 * u * t * (x2 - x1) +
               3.0 * t * t * (1.0 - x2);
    }

    // Solve sampleX(t) == x for t (Newton-Raphson with bisection
    // fallback, as browser engines do), then return sampleY(t). The
    // x tolerance is tight because where dx/dt approaches 0
    // (x1 == x2 == 0, or x1 == 1 && x2 == 0) a loose x error is a
    // much larger y error.
    double operator()(double x) const noexcept {
        if (!(x > 0.0)) return 0.0;  // also catches NaN
        if (x >= 1.0) return 1.0;
        double t = x;
        for (int i = 0; i < 8; ++i) {
            const double err = sampleX(t) - x;
            if (std::abs(err) < 1e-12) return sampleY(t);
            const double slope = sampleDerivativeX(t);
            if (std::abs(slope) < 1e-6) break;
            t -= err / slope;
            if (t < 0.0 || t > 1.0) break;
        }
        double lo = 0.0, hi = 1.0;
        t = x;
        for (int i = 0; i < 32; ++i) {
            const double v = sampleX(t);
            if (std::abs(v - x) < 1e-12) break;
            if (v < x) lo = t; else hi = t;
            t = 0.5 * (lo + hi);
        }
        return sampleY(t);
    }
};

// Shared easing tokens (Motion-style). One curve per intent, used by
// every overlay surface so the pill, highlight and pointer feel like
// one system instead of three ad-hoc phases.
inline constexpr CubicBezier kEaseOut{0.16, 1.0, 0.3, 1.0};     // entrances, settles
inline constexpr CubicBezier kEaseInOut{0.76, 0.0, 0.24, 1.0};  // travel, morphs
inline constexpr CubicBezier kEaseIn{0.7, 0.0, 0.84, 0.0};      // exits
inline constexpr CubicBezier kLinear{0.0, 0.0, 1.0, 1.0};

// Shared duration tokens, milliseconds. UI motion stays short; anything
// longer belongs to ambient loops, not transitions.
inline constexpr std::uint64_t kDurationFastMs = 120;
inline constexpr std::uint64_t kDurationBaseMs = 200;
inline constexpr std::uint64_t kDurationSlowMs = 320;

constexpr double clamp01(double v) noexcept {
    // NaN maps to 0: a poisoned input must land on the static state,
    // never reach a cast (NaN to integer is undefined behaviour).
    return !(v > 0.0) ? 0.0 : (v > 1.0 ? 1.0 : v);
}

constexpr double lerp(double from, double to, double t) noexcept {
    return from + (to - from) * clamp01(t);
}

// Absolute-time progress: a coalesced or late timer tick jumps to the
// correct value instead of drifting, matching the deadline philosophy
// already used for leases and confirmation windows. A zero duration
// resolves to the final state; a clock that moved backwards reads as
// not yet started (0), never as finished.
constexpr double progress(std::uint64_t nowMs, std::uint64_t startMs,
                          std::uint64_t durationMs) noexcept {
    if (durationMs == 0 || nowMs <= startMs) {
        return (durationMs == 0 || nowMs > startMs) ? 1.0 : 0.0;
    }
    return clamp01(static_cast<double>(nowMs - startMs) /
                   static_cast<double>(durationMs));
}

// Eased absolute-time progress in one call.
inline double easedProgress(const CubicBezier& curve, std::uint64_t nowMs,
                            std::uint64_t startMs,
                            std::uint64_t durationMs) noexcept {
    return curve(progress(nowMs, startMs, durationMs));
}

// Alpha byte for an eased 0..1 value, clamped so callers can pass
// overshooting curves without wrapping.
constexpr std::uint8_t alphaByte(double t) noexcept {
    return static_cast<std::uint8_t>(clamp01(t) * 255.0 + 0.5);
}

// Critically-damped spring for values that follow a moving target
// (audio level bars, pointer radius). Semi-implicit Euler at the
// caller's tick rate; settle() snaps when close enough so timers can
// stop instead of chasing asymptotic tails.
struct Spring {
    double value = 0.0;
    double velocity = 0.0;
    double stiffness = 170.0;  // Motion's default-ish UI spring
    double damping = 26.0;     // near-critical for stiffness 170

    void step(double target, double dtSeconds) noexcept {
        if (!(dtSeconds > 0.0) || !std::isfinite(dtSeconds) ||
            !std::isfinite(target) || !std::isfinite(stiffness) ||
            !std::isfinite(damping) || !std::isfinite(value) ||
            !std::isfinite(velocity)) {
            return;
        }
        const double dt = (std::min)(dtSeconds, 0.064);  // clamp hitches
        // Negative stiffness/damping are configuration errors, not
        // physics: unclamped they push away from the target / inject
        // energy and diverge. Clamp to zero (no pull / undamped);
        // non-finite values already returned above.
        const double k = (std::max)(stiffness, 0.0);
        const double c = (std::max)(damping, 0.0);
        // Substep: one semi-implicit step at the 64 ms clamp is
        // unstable for the default spring (damping * dt > 1) and
        // diverges under sustained slow ticks. Cap the substep by
        // frame rate, stiffness and damping so stiff springs stay
        // stable too; the substep count is capped so pathological
        // parameters cannot make a tick unbounded.
        double hMax = 1.0 / 240.0;
        if (k > 0.0) {
            hMax = (std::min)(hMax, 0.25 / std::sqrt(k));
        }
        if (c > 0.0) {
            hMax = (std::min)(hMax, 0.5 / c);
        }
        const double needed = dt / hMax;
        const int substeps =
            needed >= 16384.0 ? 16384
                              : static_cast<int>(std::ceil(needed));
        const double h = dt / substeps;
        for (int i = 0; i < substeps; ++i) {
            const double accel = k * (target - value) - c * velocity;
            velocity += accel * h;
            value += velocity * h;
        }
    }

    bool settled(double target, double epsilon = 0.001) const noexcept {
        return std::abs(value - target) < epsilon &&
               std::abs(velocity) < epsilon;
    }

    void snap(double target) noexcept {
        value = target;
        velocity = 0.0;
    }
};

// Success pulse envelope for tick phases 0..ticks: rises and falls
// smoothly with both endpoints at exactly 0, so the inset never jumps
// when the animation starts or the tick budget ends.
inline double pulseEnvelope(unsigned int phase, unsigned int ticks) noexcept {
    if (ticks == 0 || phase >= ticks) return 0.0;
    const double t = static_cast<double>(phase) / static_cast<double>(ticks);
    return kEaseInOut(t < 0.5 ? t * 2.0 : (1.0 - t) * 2.0);
}

}  // namespace lumiere_motion
