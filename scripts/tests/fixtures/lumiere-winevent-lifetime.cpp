// Pure ownership fixture. No Windows, UI Automation, WinEvent, target
// process, clipboard, or application calls: just the production lifetime
// helper, reference owners, a counter and a synthetic in-flight operation.
#include "uia_event_lifetime.h"
#include <atomic>
#include <cstdio>
#include <future>
#include <memory>
#include <thread>
#include <type_traits>
#include <utility>

using lumiere_uia_event_lifetime::ContextOwner;
using lumiere_uia_event_lifetime::Lifetime;

static_assert(!std::is_copy_constructible_v<ContextOwner>);
struct Counter { std::atomic<int> releases{0}; };
static void releaseCount(void* context) {
    static_cast<Counter*>(context)->releases.fetch_add(1);
}
static int checked=0;
static bool ok=true;
static void check(bool result,const char* label) {
    ++checked;
    if (!result) { std::fprintf(stderr,"FAIL: %s\n",label);ok=false; }
}

int main() {
    // Invalid start/failure before watcher allocation: local owner consumes
    // the retain once even without an actual worker.
    Counter earlyFailure;
    { ContextOwner owned(&earlyFailure,releaseCount); }
    check(earlyFailure.releases==1,"failed start releases the local context once");

    // Move the retain into state; failure before launching a worker drops
    // both planned owners. This is a pure ref-count scenario, not CreateThread.
    Counter launchFailure;
    {
        ContextOwner owned(&launchFailure,releaseCount);
        auto caller=std::make_shared<Lifetime>(std::move(owned));
        auto worker=caller;
        worker.reset();
        check(launchFailure.releases==0,"caller still owns context after failed worker launch");
        caller.reset();
    }
    check(launchFailure.releases==1,"failed worker launch releases context exactly once");

    // A worker still initializing after a startup timeout owns its state.
    Counter slowStart;
    {
        auto caller=std::make_shared<Lifetime>(ContextOwner(&slowStart,releaseCount));
        auto worker=caller;
        caller->requestStop();
        caller.reset();
        check(slowStart.releases==0,"startup timeout does not release worker context");
        check(!worker->admitsCallback(),"late worker cannot admit a callback after stop");
        worker.reset();
    }
    check(slowStart.releases==1,"late worker exit releases exactly once");

    // A synthetic callback can request self-stop without a join; its
    // worker reference remains valid while it finishes.
    Counter reentrant;
    {
        auto caller=std::make_shared<Lifetime>(ContextOwner(&reentrant,releaseCount));
        auto worker=caller;
        check(worker->admitsCallback(),"initial callback admission");
        caller->requestStop();
        caller.reset();
        check(reentrant.releases==0 && worker->context()==&reentrant,
              "callback context alive after reentrant caller stop");
        check(!worker->admitsCallback(),"second callback admission refused");
        worker->requestStop();
        worker.reset();
    }
    check(reentrant.releases==1,"reentrant stop/worker exit releases exactly once");

    // A synthetic in-flight operation on another thread is held deliberately
    // until the caller closes admission and releases its independent owner.
    Counter inFlight;
    auto caller=std::make_shared<Lifetime>(ContextOwner(&inFlight,releaseCount));
    std::promise<void> entered,leave;
    auto enteredSignal=entered.get_future();
    auto leaveSignal=leave.get_future();
    std::atomic<bool> admitted{false},validAfterStop{false};
    std::thread worker([state=caller,&entered,leaveSignal=std::move(leaveSignal),&admitted,&validAfterStop,&inFlight]() mutable {
        admitted.store(state->admitsCallback());
        entered.set_value();
        leaveSignal.wait();
        validAfterStop.store(!state->admitsCallback() && state->context()==&inFlight && inFlight.releases==0);
    });
    enteredSignal.wait();
    caller->requestStop();
    caller.reset();
    check(admitted.load() && inFlight.releases==0,"already admitted operation retains context after caller release");
    leave.set_value();
    worker.join();
    check(validAfterStop.load(),"in-flight context remains live but new callback admission is closed");
    check(inFlight.releases==1,"worker completion releases exactly once");

    if (!ok) return 1;
    std::printf("PASS %d pure WinEvent context/lifetime checks (no WinEvent/UIA calls)\n",checked);
    return 0;
}
