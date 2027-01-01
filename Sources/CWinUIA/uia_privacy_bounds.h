#pragma once
#include <cmath>
#include <cstdint>
#include <limits>

// Internal pure geometry. Action bounds retain the historical downward
// width/height conversion. Privacy bounds independently round outwards.
namespace lumiere_uia_bounds {
struct Box { int32_t left, top, right, bottom; };
struct Pair { Box action, privacy; };

inline bool isFourDoubleArray(unsigned dimensions, int64_t lower, int64_t upper, unsigned elementSize) {
    // Subtract after constraining to SAFEARRAY's native LONG range.
    return dimensions == 1 && elementSize == sizeof(double) &&
           lower >= INT32_MIN && lower <= INT32_MAX && upper >= INT32_MIN && upper <= INT32_MAX &&
           upper >= lower && upper - lower == 3;
}

inline bool validInteger(const Box& box, bool area) {
    const auto w = int64_t(box.right) - box.left, h = int64_t(box.bottom) - box.top;
    return w >= (area ? 1 : 0) && h >= (area ? 1 : 0) && w <= INT32_MAX && h <= INT32_MAX;
}

inline bool axis(double origin, double width, int32_t& lower, int32_t& actionUpper, int32_t& maskUpper) {
    if (!std::isfinite(origin) || !std::isfinite(width) || width < 0) return false;
    const double end = origin + width;
    if (!std::isfinite(end) || (width > 0 && end <= origin)) return false;
    const double lo = std::floor(origin);
    const double actionEnd = lo + std::floor(width);
    double maskEnd = std::ceil(end);
    // Error-free addition remainder: if the computed end is an integer
    // but rounded down, cover the sliver beyond that integer too.
    const double recoveredWidth = end - origin;
    const double residual = (origin - (end - recoveredWidth)) + (width - recoveredWidth);
    if (maskEnd == end && residual > 0) maskEnd += 1;
    const double limitMin = double(INT32_MIN), limitMax = double(INT32_MAX);
    if (lo < limitMin || lo > limitMax || actionEnd < lo || actionEnd > limitMax ||
        maskEnd < lo || maskEnd > limitMax || actionEnd - lo > limitMax || maskEnd - lo > limitMax)
        return false;
    lower = static_cast<int32_t>(lo);
    actionUpper = static_cast<int32_t>(actionEnd);
    maskUpper = static_cast<int32_t>(maskEnd);
    return true;
}

inline bool convert(const double* data, Pair& out, bool& hasPrivacy) {
    hasPrivacy = false;
    if (!data) return false;
    Pair result{};
    if (!axis(data[0], data[2], result.action.left, result.action.right, result.privacy.right) ||
        !axis(data[1], data[3], result.action.top, result.action.bottom, result.privacy.bottom)) return false;
    result.privacy.left = result.action.left;
    result.privacy.top = result.action.top;
    // A genuinely zero-area control supplies no secure-coverage proof even if
    // outward rounding of its fractional origin would cover one pixel.
    hasPrivacy = data[2] > 0 && data[3] > 0 && validInteger(result.privacy, true);
    out = result;
    return validInteger(result.action, false);
}
}
