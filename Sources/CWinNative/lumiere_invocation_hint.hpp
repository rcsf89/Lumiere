#pragma once
#include <array>

namespace lumiere_invocation_hint {
// No draft text enters this helper. The caller measures only complete static
// candidates using the current label font/DPI. Never truncate a command token.
constexpr int extraHeight(int basePx, int hintPx, int availablePx) noexcept {
    return basePx > 0 && hintPx > 0 && availablePx >= basePx &&
        hintPx <= availablePx - basePx ? hintPx : 0;
}

template <class Measure>
const wchar_t* fittingText(int availablePx, const std::array<const wchar_t*, 3>& texts,
                           Measure measure) {
    if (availablePx <= 0) return L"";
    for (const auto* text : texts) {
        const int width = measure(text);
        if (width > 0 && width <= availablePx) return text;
    }
    return L""; // the full help remains available in the edit control tooltip
}
}
