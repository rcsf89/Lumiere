#ifndef LUMIERE_UIA_MEDIA_SLIDER_RECEIPT_H
#define LUMIERE_UIA_MEDIA_SLIDER_RECEIPT_H

#include <cmath>
#include "lumiere_uia.h"

namespace media_slider {
// Numeric seconds only. A 0..1 or 0..100 range is usually a fraction rather
// than time; no percentage-to-duration guess. A very small increment cannot
// be distinguished from playback progress by this conservative receipt.
inline bool valid(const lumiere_uia_media_slider_reading& s) {
    return s.handle_generation != 0 && std::isfinite(s.value) &&
        std::isfinite(s.minimum) && std::isfinite(s.maximum) && std::isfinite(s.small_change) &&
        s.minimum >= 0.0 && s.maximum <= 86400.0 && s.maximum > s.minimum &&
        s.maximum != 1.0 && s.maximum != 100.0 &&
        s.value >= s.minimum && s.value <= s.maximum && s.small_change >= 2.0 &&
        s.small_change <= s.maximum - s.minimum &&
        s.right > s.left && s.bottom > s.top;
}
inline bool sameBaseline(const lumiere_uia_media_slider_reading& before,
                         const lumiere_uia_media_slider_reading& now) {
    return valid(before) && valid(now) && before.handle_generation == now.handle_generation &&
        before.value == now.value && before.minimum == now.minimum && before.maximum == now.maximum &&
        before.small_change == now.small_change && before.left == now.left && before.top == now.top &&
        before.right == now.right && before.bottom == now.bottom;
}
// The requested native AXIncrement/Decrement may perform exactly one
// explicit small change and never cross the person's time goal. No clamp,
// arbitrary SetValue, inverse, zero-effect or guessed range/step.
inline bool safeStep(const lumiere_uia_media_slider_reading& before, int forward,
                     double target, double goal) {
    if (!valid(before) || (forward != 0 && forward != 1) ||
        !std::isfinite(target) || !std::isfinite(goal) ||
        goal < before.minimum || goal > before.maximum ||
        target < before.minimum || target > before.maximum) return false;
    const double exact = before.value + (forward ? before.small_change : -before.small_change);
    if (!std::isfinite(exact) || exact != target || target == before.value) return false;
    return forward ? target > before.value && target <= goal
                   : target < before.value && target >= goal;
}
}
#endif
