#include "../../Sources/CWinNative/lumiere_reply_latency.hpp"
#include <iostream>

int main() {
    using namespace lumiere_reply_latency;
    int assertions=0;
#define TEST(x) do { if (!(x)) { std::cerr << "FAIL " << __LINE__ << ": " #x "\n";return 1; } ++assertions; } while(0)
    Probe p;
    Tick now=1000, clockReads=0;
    auto clock=[&](){++clockReads;return now;};
    TEST(!p.submission(clock).revision && clockReads==0);
    Summary out{};
    TEST(!p.snapshot(0,out) && !out.enabled);
    p.issueControl(1);
    TEST(!p.control(0,1,1000));
    TEST(!p.control(1,1,0));
    std::atomic<Tick> mirror{2};
    TEST(!p.control(1,1,1000,&mirror));
    mirror=1;
    TEST(p.control(1,1,1000,&mirror));
    TEST(!p.control(1,1,1000,&mirror));
    auto prior=p.submission(clock);
    TEST(prior.revision && clockReads==1);
    p.closeControl();
    TEST(!p.snapshot(1,out));
    TEST(!p.accept(prior,0,1).revision && !p.accept(prior,3,0).revision);
    for (Tick i=1;i<=160;++i) {
        now=10000+i*1000;
        const auto shot=p.submission(clock);
        const auto a=p.accept(shot,i+1,1);
        TEST(a.revision && a.serial==i);
        TEST(!p.accept(shot,i+1,1).revision);
        now+=i; p.complete(a,clock);
        p.success(a,now+1000); // cannot replace the first measurement
        if (i>1) TEST(!p.accept(shot,i,1).revision);
    }
    p.issueControl(162);
    TEST(p.snapshot(162,out));
    TEST(out.enabled && out.retained==128 && out.observed==128 && !out.notObserved);
    TEST(out.p50Ms==96 && out.p95Ms==154);
    TEST(!p.snapshot(161,out) && !out.enabled);
    // Failed or superseded attempts never become observations.
    TEST(p.control(162,1,1000));
    const auto fresh=p.submission(clock);
    const auto a=p.accept(fresh,163,1);
    TEST(a.revision && a.revision!=prior.revision && a.serial==1);
    p.success(a,a.started-1); // reversed clock
    TEST(!p.accept(fresh,163,1).revision);
    const auto b=p.accept(fresh,164,1);
    TEST(b.serial==2);
    p.success(a,now+10); // late completion for an older accepted attempt
    p.success(b,now+20);
    const auto noClock=p.accept(p.submission([](){return Tick{0};}),165,1);
    p.success(noClock,now+10);
    p.issueControl(166);
    TEST(p.snapshot(166,out) && out.retained==3 && out.observed==1 && out.notObserved==2);
    TEST(out.p50Ms==20 && out.p95Ms==20);
    TEST(p.control(166,2));
    const auto disabledReads=clockReads;
    p.complete(b,clock);
    TEST(clockReads==disabledReads); // an old completion after reset cannot clock
    TEST(p.snapshot(166,out) && !out.enabled && !out.retained && !out.observed && !out.notObserved);
    p.issueControl(167);
    TEST(p.control(167,1,1000));
    TEST(!p.accept(prior,168,1).revision); // old revision
    p.reset();p.issueControl(169);
    TEST(p.snapshot(169,out) && !out.enabled && !out.retained);
    // Same physical voice admission can own a later managed generation, but
    // older generations never add observations or change the prior percentile.
    TEST(p.control(169,1,1000));
    const auto shot=p.submission(clock);
    const auto one=p.accept(shot,170,7);
    TEST(one.serial==1);
    TEST(!p.accept(shot,170,6).revision);
    const auto two=p.accept(shot,170,8);
    TEST(two.serial==2);
    p.success(two,now+10);
    p.issueControl(171);
    TEST(p.snapshot(171,out) && out.retained==2 && out.observed==1 && out.notObserved==1);
    std::cout << assertions << " numeric latency checks passed (synthetic monotonic clock, no Windows or capture).\n";
}
