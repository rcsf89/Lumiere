#pragma once
#include <climits>
#include <cstddef>
#include <cstdint>

// Pure checked arithmetic for native UIA traversal. Preserve the existing
// 20× + 500 visit policy and page allowances for every representable query.
namespace lumiere_uia_walk_budget {
constexpr bool visits(int elements, int alreadyVisited, int& out) {
    if (elements <= 0 || alreadyVisited < 0) return false;
    const auto value = int64_t(elements) * 20 + 500 + alreadyVisited;
    if (value > INT_MAX) return false;
    out = static_cast<int>(value);
    return true;
}
constexpr bool extendElements(size_t emitted, int allowed, int& out) {
    if (allowed <= 0 || emitted > static_cast<size_t>(INT_MAX - allowed)) return false;
    out = static_cast<int>(emitted) + allowed;
    return true;
}
}
