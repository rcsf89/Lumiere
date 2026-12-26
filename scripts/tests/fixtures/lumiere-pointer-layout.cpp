// Compile as a standalone C++20 translation unit; no Win32 or device calls.
#include "../../../Sources/CWinNative/lumiere_pointer_layout.h"
#include <limits>

using lumiere_pointer::forTarget;

constexpr int displayScale(int x, int y) {
    // Deliberate gap, left display at 150%, upper display at 200%.
    if (x >= -1600 && x < 0 && y >= 0 && y < 900) return 150;
    if (x >= 0 && x < 1600 && y >= -900 && y < 0) return 200;
    if (x >= 0 && x < 1600 && y >= 0 && y < 900) return 100;
    return 0;
}
constexpr bool target(double x, double y, int mode, int size, int px, int py, float scale) {
    const auto r = forTarget(x, y, mode, false, displayScale);
    return r.size == size && r.left + r.size / 2 == px &&
           r.top + r.size / 2 == py && r.scale == scale;
}
static_assert(target(100, 70, 1, 44, 100, 70, 1.0f));
static_assert(target(-801, 300, 2, 66, -801, 300, 1.5f));
static_assert(target(400, -761, 3, 88, 400, -761, 2.0f));
static_assert(target(-1, 300, 1, 66, -1, 300, 1.5f)); // guide straddles the boundary
static_assert(target(0, 300, 1, 44, 0, 300, 1.0f));
static_assert(target(25, -1.75, 1, 88, 25, -1, 2.0f));
static_assert(target(-104.9, 0.9, 3, 66, -104, 0, 1.5f));
static_assert(forTarget(-1, -1, 1, false, displayScale).size == 0); // gap, no primary fallback
constexpr auto fractional = forTarget(-11, -7, 1, false, [](int, int) { return 125; });
static_assert(fractional.size == 56 && fractional.left + 28 == -11 && fractional.top + 28 == -7);
static_assert(forTarget(1, 1, 1, false, [](int, int) {return 80;}).size == 0);
static_assert(forTarget(1, 1, 1, false, [](int, int) {return 501;}).size == 0);

constexpr bool noLookup(double x, double y, int mode, bool stopped) {
    int queries = 0;
    const auto r = forTarget(x, y, mode, stopped, [&queries](int, int) { ++queries; return 100; });
    return !r.size && !queries;
}
static_assert(noLookup(-107, 58, 2, true));   // stopped during a pulse at a negative coordinate
static_assert(noLookup(-107, 58, 0, false));  // queued render after dismissal
static_assert(noLookup(1, 1, 4, false));
static_assert(noLookup(2'000'000'001.0, 1, 1, false));
static_assert(noLookup(1, std::numeric_limits<double>::quiet_NaN(), 1, false));
static_assert(noLookup(-std::numeric_limits<double>::infinity(), 1, 1, false));
int main() { return 0; }