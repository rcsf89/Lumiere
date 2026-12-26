// Portable, offline reducer fixture. No Windows UI, keyboard, capture or providers.
#include "../../../Sources/CWinNative/objective_progress.hpp"
#include <cassert>
#include <cwchar>
#include <cstdio>
static bool says(const wchar_t* actual, const wchar_t* expected) {
    return actual && std::wcscmp(actual,expected) == 0;
}
int main() {
    const std::string a="11111111-1111-4111-8111-111111111111";
    const std::string b="22222222-2222-4222-8222-222222222222";
    const std::string c="33333333-3333-4333-8333-333333333333";
    LumiereObjectiveProgress p;
    assert(!p.permitsCompletion() && !p.caption(2));
    const auto ta = p.admitText();
    assert(!p.accept(1,ta,"private text") && !p.accept(2,ta,a));
    assert(!p.accept(1,0,a) && p.accept(1,ta,a) && !p.accept(1,ta,a));
    assert(says(p.caption(2),L"A pensar \u00b7 pedido pendente") && says(p.caption(3),L"A trabalhar \u00b7 pedido em curso"));
    for (int state : {0,1,4,5,6,7,8}) assert(!p.caption(state));
    assert(!p.permitsCompletion() && !p.accept(2,ta,b) && !p.accept(9,ta,a));
    assert(!p.accept(6,ta,a)); // terminal without local effect
    assert(p.accept(2,ta,a) && !p.accept(2,ta,a));
    assert(!p.permitsCompletion() && !p.caption(8)); // applied is NOT terminal
    assert(says(p.caption(2),L"A pensar \u00b7 a\u00e7\u00e3o local aplicada"));
    assert(p.accept(3,ta,a) && !p.accept(6,ta,a));
    assert(says(p.caption(6),L"A\u00e7\u00e3o bloqueada; houve efeito local"));
    assert(p.accept(5,ta,a) && !p.caption(7) && !p.caption(6) && !p.caption(2)); // sealed blocked cannot relabel a later voice error
    const auto tb = p.admitText(), tc = p.admitText();
    assert(tc > tb && tb > ta);
    assert(!p.accept(1,ta,a) && !p.accept(1,tb,b)); // delayed begins A and B in C
    assert(p.accept(1,tc,c));
    assert(!p.accept(6,ta,a) && !p.accept(6,tb,b) && !p.accept(6,tc,a));
    assert(p.accept(2,tc,c) && !p.permitsCompletion());
    assert(!p.accept(4,ta,a) && !p.accept(6,tc,b));
    assert(p.accept(6,tc,c) && p.permitsCompletion() && says(p.caption(8),L"A\u00e7\u00e3o local conclu\u00edda"));
    assert(!p.accept(6,tc,c) && !p.accept(1,tc,c)); // no pulse/restart twice
    p.invalidate(); // Stop, lock, voice takeover
    assert(!p.accept(1,tc,c) && !p.accept(6,tc,c) && !p.caption(8));
    const auto td = p.admitText();
    p.invalidate(); // Stop BEFORE that admission's begin reaches the UI
    assert(!p.accept(1,td,a));
    const auto te = p.admitText();
    assert(!p.accept(1,td,a) && p.accept(1,te,b));
    assert(p.accept(7,te,b) && p.accept(2,te,b) && !p.accept(6,te,b)); // generic validation/execution failure, then effect
    assert(p.accept(5,te,b) && !p.caption(3) && !p.permitsCompletion());
    const auto tf = p.admitText();
    assert(p.accept(1,tf,c) && p.accept(2,tf,c) && p.accept(5,tf,c));
    assert(!p.accept(6,tf,c) && !p.permitsCompletion()); // finished without correlated terminal proof
    const auto voice = p.admitText();
    assert(p.accept(1, voice, b) && p.accept(8,voice,b) && p.scrolling);
    assert(!p.permitsCompletion() && !p.accept(6,voice,b)); // scroll can be vetoed; not proof of success
    assert(!p.accept(8,voice,a) && !p.accept(8,voice,b)); // stale/duplicate scope
    p.invalidate(); assert(!p.scrolling && !p.accept(8,voice,b));
    p.issued = UINT64_MAX;
    assert(!p.admitText() && !p.accept(1,tf,c)); // no wrap or reused admission
    std::puts("Objective progress fixture passed (native admission, A-B-C, terminal identity, refusal, failure, Stop and sealed reset).");
}
