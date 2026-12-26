#include "lumiere_settings_presentation.h"
#include <cstdio>

int main() {
    SettingsPresentationTicket request;
    int count = 0;
#define CHECK(condition) do { if (!(condition)) { std::fprintf(stderr, "FAIL line %d\n", __LINE__); return 1; } ++count; } while (false)
    CHECK(!request.take(0, true));
    CHECK(request.issue(false) == 0);
    CHECK(!request.owns(request.generation(), true));

    // Reply queued in the app, before a native lock and unlock.
    const auto pending = request.issue(true);
    CHECK(pending != 0);
    const auto interruptedMenu = request.generation();
    request.cancel(); // Native unavailable callback.
    CHECK(request.generation() != interruptedMenu);
    CHECK(!request.take(pending, false));
    CHECK(!request.take(pending, true)); // Unlock does not reissue it.
    CHECK(!request.owns(pending, true));

    // Lock after the native queue has already consumed the reply, during
    // synchronous window work that can let a WTS callback reenter the thread.
    const auto opening = request.issue(true);
    CHECK(opening != pending);
    CHECK(request.take(opening, true));
    CHECK(request.owns(opening, true));
    CHECK(!request.owns(opening, false));
    CHECK(!request.take(opening, true)); // no duplicate consumption
    request.cancel();
    CHECK(!request.owns(opening, true));

    // A replacement may complete while the older reply is still queued.
    const auto first = request.issue(true);
    const auto second = request.issue(true);
    CHECK(first && second && first != second);
    CHECK(!request.take(first, true));
    CHECK(request.take(second, true));
    CHECK(request.owns(second, true));

    // Reentrant replacement during window presentation invalidates final activation.
    const auto third = request.issue(true);
    CHECK(!request.owns(second, true));
    CHECK(request.take(third, true));
    CHECK(request.owns(third, true));

    // Escape, Close or X interrupts the same in-progress presentation.
    request.cancel();
    CHECK(!request.owns(third, true));
    CHECK(!request.take(third, true));
    const auto fourth = request.issue(true);
    request.cancel(); // Close with the reply not yet dispatched.
    CHECK(!request.take(fourth, true));
    const auto fresh = request.issue(true);
    CHECK(fresh && fresh != fourth);
    CHECK(request.take(fresh, true) && request.owns(fresh, true));
    CHECK(!request.take(fourth, true));
    std::printf("PASS %d native Settings ticket assertions (no desktop)\n", count);
}
