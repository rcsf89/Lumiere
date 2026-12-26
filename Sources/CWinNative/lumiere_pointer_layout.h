#pragma once

// Private presentation geometry. This helper has no window or input dependencies.
namespace lumiere_pointer {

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
    const int half = (22 * percent + 99) / 100;
    return {px - half, py - half, 2 * half, percent / 100.0f};
}

} // namespace lumiere_pointer