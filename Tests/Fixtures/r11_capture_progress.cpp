#include "lumiere_capture_progress.h"
#include <cassert>
#include <cstdint>
#include <iostream>
#include <limits>

int main() {
    using Progress = lumiere::CapturePacketProgress;
    using Tick = Progress::Tick;
    int checks = 0;
    auto expect = [&](bool pass) { ++checks; assert(pass); };
    expect(Progress::noPacketTimeoutMS == 5000);

    // No first packet, ordinary polling, and exact expiry. Repeated polls must
    // never renew the budget, even in a nominally working capture thread.
    Progress neverDelivered(100);
    expect(neverDelivered.live(100));
    for (Tick t = 105; t < 5100; t += 5) assert(neverDelivered.live(t));
    expect(neverDelivered.live(5099));
    expect(!neverDelivered.live(5100));
    expect(!neverDelivered.markDelivery(5101, 160));
    expect(!neverDelivered.live(5102));

    // Real digital silence has a valid packet with frames (no RMS test). A
    // valid nonempty packet resets the allowance; empty/zero frames do not.
    Progress quiet(0);
    expect(quiet.markDelivery(4999, 160));
    expect(quiet.live(9998));
    expect(quiet.markDelivery(9998, 160));
    expect(!quiet.markDelivery(10000, 0));
    expect(quiet.live(14997));
    expect(!quiet.live(14998));

    // Empty frames are not progress, even if repeatedly received after Start.
    Progress zeroFrames(10);
    expect(!zeroFrames.markDelivery(2000, 0));
    expect(!zeroFrames.markDelivery(5009, 0));
    expect(zeroFrames.live(5009));
    expect(!zeroFrames.markDelivery(5010, 0));
    expect(!zeroFrames.markDelivery(5011, 160));

    // Packet acquired before the allowance, delivery after it: deny late.
    Progress driverLate(10000);
    expect(driverLate.live(14999));
    expect(!driverLate.markDelivery(15000, 320));
    expect(!driverLate.markDelivery(15001, 320));

    // A resumed or stalled owner does not acquire a fresh authorization just
    // because a packet is available again. A new explicit capture is independent.
    Progress suspended(25);
    expect(suspended.markDelivery(30, 320));
    expect(!suspended.live(100030));
    expect(!suspended.markDelivery(100031, 320));
    Progress newExplicit(100032);
    expect(newExplicit.live(100032));
    expect(newExplicit.markDelivery(100033, 320));
    expect(!suspended.live(100033));

    // Backward fake clock and near-uint64 maximum arithmetic are fail-closed.
    Progress backward(500);
    expect(backward.live(600));
    expect(!backward.live(599));
    expect(!backward.markDelivery(601, 160));
    const Tick max = (std::numeric_limits<Tick>::max)();
    Progress nearMax(max - 5000);
    expect(nearMax.live(max - 1));
    expect(!nearMax.live(max));
    Progress renewNearMax(max - 5000);
    expect(renewNearMax.markDelivery(max - 1, 1));
    expect(renewNearMax.live(max));
    expect(!renewNearMax.live(0));
    expect(!renewNearMax.markDelivery(max, 1));

    std::cout << "PASS " << checks << " capture packet progress checks + 999 ordinary empty polls\n";
}
