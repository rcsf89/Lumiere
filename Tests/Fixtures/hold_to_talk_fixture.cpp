// Standalone fixture: all key events, clocks and PCM below are synthetic.
// cl /nologo /std:c++17 /EHsc Tests\Fixtures\hold_to_talk_fixture.cpp
#include "../../Sources/CWinNative/lumiere_hold_to_talk.h"
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <vector>

using P = lumiere::HoldToTalk;
#define CHECK(expr) do { ++checks; if (!(expr)) { std::fprintf(stderr, "failed line %d\n", __LINE__); return 1; } } while (false)
int main() {
    int checks = 0, deliveries = 0;
    P h;
    P::Context c{true, true, 7};
    P::Key k{true, true, true, false}, injected{true, false, true, false},
           altGr{true, true, false, false}, repeated{true, true, true, true},
           unrelated{false, true, true, false};
    const std::int16_t data[] = {-4, 99};
    auto no = [&](auto...) { std::abort(); };
    auto receive = [&](P::Token token, std::uint64_t epoch, const std::int16_t* pcm, std::size_t count) {
        if (!token || epoch != c.epoch || count != 2 || pcm[0] != -4 || pcm[1] != 99) std::abort();
        ++deliveries;
    };

    CHECK(!h.down({},k,1)); CHECK(!h.down({true,false,7},k,1));
    CHECK(!h.down(c,injected,1)); CHECK(!h.down(c,altGr,1)); CHECK(!h.down(c,repeated,1));
    CHECK(!h.down(c,unrelated,1));
    auto t = h.down(c,k,10); CHECK(t);
    CHECK(!h.down(c,repeated,11)); CHECK(!h.down(c,k,11));
    CHECK(h.append(t,c,12,data,2)); CHECK(!h.up(t,c,unrelated,13,no));
    CHECK(deliveries == 0); CHECK(h.up(t,c,k,14,receive)); CHECK(deliveries == 1);
    CHECK(!h.up(t,c,k,15,no)); CHECK(!h.append(t,c,15,data,2));

    auto retired = t;
    t=h.down(c,k,20); CHECK(t != 0 && t != retired);
    CHECK(!h.append(retired,c,21,data,2)); CHECK(!h.up(retired,c,k,22,no));
    CHECK(h.append(t,c,23,data,2)); h.cancel();
    CHECK(!h.down(c,k,24)); CHECK(!h.append(t,c,24,data,2));
    CHECK(!h.up(t,c,injected,25,no)); CHECK(!h.down(c,k,26)); CHECK(!h.up(t,c,k,27,no));

    // Stop, focus lost, lock and a new session epoch all close the capture.
    for (P::Context lost : {P::Context{false,true,7}, {true,false,7}, {true,true,8}}) {
        t=h.down(c,k,30); CHECK(t); CHECK(h.append(t,c,31,data,2));
        CHECK(!h.maintain(lost,32)); CHECK(!h.up(t,c,k,33,no)); // restored before key up
    }
    t=h.down(c,k,40); CHECK(t); CHECK(h.append(t,c,41,data,2));
    CHECK(!h.up(t,{true,true,8},k,42,no));
    t=h.down(c,k,50); CHECK(t); CHECK(h.append(t,c,51,data,2));
    CHECK(!h.up(t,c,injected,52,no)); CHECK(!h.up(t,c,k,53,no));
    t=h.down(c,k,60); CHECK(t); CHECK(h.append(t,c,61,data,2)); CHECK(!h.up(t,c,altGr,62,no));

    t=h.down(c,k,100); CHECK(t); CHECK(h.append(t,c,101,data,2));
    CHECK(!h.maintain(c,100+P::maxHoldMS)); CHECK(!h.down(c,repeated,101+P::maxHoldMS));
    CHECK(!h.up(t,c,k,102+P::maxHoldMS,no));
    t=h.down(c,k,20000); CHECK(t); CHECK(!h.append(t,c,19999,data,2)); CHECK(!h.up(t,c,k,20001,no));
    t=h.down(c,k,21000); CHECK(t); CHECK(!h.up(t,c,k,21001,no)); // empty
    t=h.down(c,k,21100); CHECK(t); CHECK(!h.append(t,c,21101,nullptr,1)); CHECK(!h.up(t,c,k,21102,no));
    t=h.down(c,k,21200); CHECK(t);
    CHECK(!h.append(t,c,21201,data,(std::numeric_limits<std::size_t>::max)())); CHECK(!h.up(t,c,k,21202,no));
    std::vector<std::int16_t> exact(P::maxSamples,2);
    t=h.down(c,k,22000); CHECK(t); CHECK(h.append(t,c,22001,exact.data(),exact.size()));
    CHECK(!h.append(t,c,22002,data,1)); CHECK(!h.up(t,c,k,22003,no));
    t=h.down(c,k,23000); CHECK(t); CHECK(h.append(t,c,23001,exact.data(),exact.size()));
    CHECK(h.up(t,c,k,23002,[&](auto,auto,const auto* pcm,std::size_t n) {
        if(n != P::maxSamples || pcm[n-1]!=2) std::abort(); ++deliveries;
    }));
    CHECK(deliveries == 2);
    t=h.down(c,k,24000); CHECK(t); CHECK(h.append(t,c,24001,data,2));
    bool downRejected = false, upRejected = false, didThrow = false;
    try {
        h.up(t,c,k,24002,[&](auto,auto,const auto*,std::size_t) {
            downRejected = !h.down(c,k,24002);
            upRejected = !h.up(t,c,k,24002,no);
            throw 1;
        });
    } catch (int) { didThrow = true; }
    CHECK(downRejected); CHECK(upRejected); CHECK(didThrow);
    t=h.down(c,k,25000); CHECK(t); h.cancel(); CHECK(!h.up(t,c,k,25001,no));
    std::printf("hold-to-talk: %d synthetic checks passed, 2 normal deliveries, 1 consumer error\n",checks);
    return 0;
}
