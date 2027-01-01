#include "../../Sources/CWinUIA/uia_cache_policy.h"
#include <cassert>
#include <cstdio>
using namespace lumiere_uia_cache_policy;
int main() {
    int checks = 0;

    // Name: a supplied empty BSTR from a built cache is a value, not a
    // miss — no live round trip for every unnamed element.
    assert(!liveNameFallback(true, true, true)); ++checks;
    // A supplied non-empty name never needed the fallback either.
    assert(!liveNameFallback(true, true, false)); ++checks;
    assert(!liveNameFallback(true, false, false)); ++checks;
    assert(!liveNameFallback(false, false, false)); ++checks;
    // Cache build failed: the empty name is unvouched, re-read live
    // (the pre-existing fallback path, preserved).
    assert(liveNameFallback(false, true, true)); ++checks;
    assert(liveNameFallback(false, false, true)); ++checks;
    // Cache built but the cached read supplied no BSTR (miss,
    // unsupported, null BSTR): re-read live.
    assert(liveNameFallback(true, false, true)); ++checks;

    // Rect: only a usable cached rectangle skips the live re-read;
    // missing and malformed both keep the existing fallback.
    assert(!liveRectFallback(CachedValue::supplied)); ++checks;
    assert(liveRectFallback(CachedValue::missing)); ++checks;
    assert(liveRectFallback(CachedValue::malformed)); ++checks;

    std::printf("r13_uia_cache_policy: %d assertions passed (no COM).\n", checks);
}
