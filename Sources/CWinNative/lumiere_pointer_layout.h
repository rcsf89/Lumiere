#pragma once

// Private presentation geometry. This helper has no window or input dependencies.
namespace lumiere_pointer {

// Fixed logical artwork geometry, independent of the desktop pixels. The
// casing stays inside the existing 22-unit half-extent at every DPI.
namespace artwork {
inline constexpr int halfExtent=22;
inline constexpr float guideRadius=14.0f, guideStroke=2.0f, guideCasingStroke=5.0f;
inline constexpr float waitDotLeft=-14.0f, waitDotSpacing=12.0f, waitDotRadius=3.0f;
inline constexpr float waitDotDiameter=2.0f*waitDotRadius, waitCasingBorder=2.0f;
inline constexpr float waitCasingDiameter=waitDotDiameter+2.0f*waitCasingBorder, waitWave=4.0f;
inline constexpr int casingRed=24,casingGreen=24,casingBlue=28,guideAlpha=220;
static_assert(guideRadius+guideCasingStroke/2.0f <= halfExtent);
static_assert(waitDotLeft-waitCasingBorder >= -halfExtent);
static_assert(waitDotLeft+2.0f*waitDotSpacing+waitDotDiameter+waitCasingBorder <= halfExtent);
static_assert(waitWave+waitDotRadius+waitCasingBorder <= halfExtent);
} // namespace artwork

struct Layout {
    int left = 0, top = 0, size = 0; // zero size means hide, never use a fallback monitor
    float scale = 0;
};

template <typename ScaleAt>
constexpr Layout forTarget(double x, double y, int mode, bool stopped, ScaleAt scaleAt) {
    // Match the native input driver's truncation for valid physical coordinates.
    // Reject malformed/out-of-range points rather than inventing a visible target.
    constexpr double limit = 2'000'000'000.0;
    if (stopped || mode < 1 || mode > 3 ||
        !(x >= -limit && x <= limit && y >= -limit && y <= limit)) return {};
    const int px = static_cast<int>(x), py = static_cast<int>(y);
    const int percent = scaleAt(px, py);
    if (percent < 100 || percent > 500) return {}; // bounds of DEVICE_SCALE_FACTOR
    // Round half-extent UP: preserve the anchor exactly even with fractional scaling,
    // ensure the outermost stroke fits, and never multiply either screen coordinate.
    const int half = (artwork::halfExtent * percent + 99) / 100;
    return {px - half, py - half, 2 * half, percent / 100.0f};
}

} // namespace lumiere_pointer