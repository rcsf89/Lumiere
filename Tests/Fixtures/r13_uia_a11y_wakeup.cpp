#include "../../Sources/CWinUIA/uia_a11y_wakeup.h"
#include <cassert>
#include <cstdio>
using namespace lumiere_uia_a11y_wakeup;
int main() {
    int checks = 0;
    // Constants the Windows send relies on.
    assert(kUiaRootObjectId == -25); ++checks;
    assert(kWakeTimeoutMs > 0 && kWakeTimeoutMs <= 1000); ++checks;
    assert(kWakeBudgetMs >= kWakeTimeoutMs); ++checks;
    assert(kMaxWakeChildren > 0 && kMaxWakeChildren <= 128); ++checks;
    assert(kRetryDelayMs > 0 && kRetryDelayMs <= 1000); ++checks;
    assert(kShallowNodeThreshold >= 1); ++checks;

    // shouldWake: only a valid foreign window with a real tree walk.
    assert(shouldWake(true, false, 8)); ++checks;
    assert(shouldWake(true, false, -1)); ++checks;  // negative = default depth
    assert(!shouldWake(true, false, 0)); ++checks;  // window alone, no tree
    assert(!shouldWake(false, false, 8)); ++checks;
    assert(!shouldWake(true, true, 8)); ++checks;   // own process: never
    assert(!shouldWake(false, true, 0)); ++checks;

    // shouldRetry: exactly once, only for a successful shallow walk.
    assert(shouldRetry(0, false, 8, false)); ++checks;
    assert(shouldRetry(1, false, 8, false)); ++checks;
    assert(shouldRetry(kShallowNodeThreshold, false, 8, false)); ++checks;
    assert(!shouldRetry(kShallowNodeThreshold + 1, false, 8, false)); ++checks;
    assert(!shouldRetry(500, false, 8, false)); ++checks;
    assert(!shouldRetry(1, true, 8, false)); ++checks;   // truncated = large
    assert(!shouldRetry(1, false, 0, false)); ++checks;  // window-alone query
    assert(!shouldRetry(1, false, 8, true)); ++checks;   // already retried
    assert(!shouldRetry(-1, false, 8, false)); ++checks; // failed walk: closed
    assert(shouldRetry(2, false, -1, false)); ++checks;

    std::printf("r13_uia_a11y_wakeup: %d assertions passed (no COM).\n", checks);
}
