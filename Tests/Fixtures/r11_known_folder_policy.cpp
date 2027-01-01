#include "known_folder_policy.hpp"
#include <cassert>
#include <iostream>

int main() {
    using namespace known_folder;
    unsigned cases = 0;
    auto check = [&](bool yes) { assert(yes); ++cases; };
    // These are synthetic comparison facts from complete local path + PIDL
    // resolution, never folder names or a title match.
    check(compare(true, true, true, true) == requested); // current/relocated exact
    check(compare(true, false, false, false) == different); // same basename, other root
    check(compare(true, false, false, false) == different); // path prefix only
    check(compare(true, false, true, true) == unavailable); // same spelling, different namespace item
    check(compare(true, true, false, true) == unavailable); // case difference alone is not sufficient
    check(compare(true, false, false, true) == unavailable); // case-sensitive siblings
    check(compare(true, true, false, false) == unavailable); // PIDL/path disagreement
    check(compare(false, true, true, true) == unavailable); // missing/virtual/truncated
    // Same exact HWND/geometry throughout, but a delayed OS-resolution
    // callback navigates Explorer to another folder. A stale initial match
    // cannot survive the final read after that callback.
    Location active = requested;
    unsigned reads = 0, registrations = 0;
    auto read = [&] { ++reads; return active; };
    auto changeDuringResolution = [&] { ++registrations; active = different; return true; };
    check(stableObservation(read, changeDuringResolution, read) == unavailable && reads == 2 && registrations == 1);
    active = requested;
    reads = registrations = 0;
    check(stableObservation(read, [&] { ++registrations; return true; }, read) == requested &&
          reads == 2 && registrations == 1);
    reads = registrations = 0;
    check(stableObservation(read, [&] { ++registrations; return false; }, read) == unavailable &&
          reads == 1 && registrations == 1); // changed known-folder registration
    active = unavailable;
    reads = registrations = 0;
    check(stableObservation(read, [&] { ++registrations; return true; }, read) == unavailable &&
          reads == 1 && registrations == 0); // no extra metadata after unknown
    active = different;
    reads = registrations = 0;
    check(stableObservation(read, [&] { ++registrations; active = requested; return true; }, read) == unavailable &&
          reads == 2 && registrations == 1); // no new open on a changed same-window baseline
    Match good{12};
    check(good.add(8, 8) && good.add(12, 12) && good.add(9, 9) && good.unique());
    Match absent{12};
    check(absent.add(8, 8) && !absent.unique());
    Match duplicate{12};
    check(duplicate.add(12, 12) && !duplicate.add(12, 12) && !duplicate.unique());
    Match tab{12};
    check(tab.add(12, 12) && !tab.add(14, 12) && !tab.unique());
    Match childOnly{12};
    check(!childOnly.add(14, 12) && !childOnly.unique());
    Match wrongRoot{12};
    check(!wrongRoot.add(12, 15) && !wrongRoot.unique());
    Match invalid{12};
    check(!invalid.add(0, 0) && !invalid.unique());
    std::cout << cases << " known folder native policy cases passed\n";
}
