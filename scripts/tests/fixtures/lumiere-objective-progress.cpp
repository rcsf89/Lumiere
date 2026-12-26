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
    assert(!p.accept(1,"private text") && !p.accept(2,a));
    assert(p.accept(1,a) && !p.accept(1,a));
    assert(says(p.caption(2),L"A pensar \u00b7 pedido pendente") && says(p.caption(3),L"A trabalhar \u00b7 pedido em curso"));
    for (int state : {0,1,4,5,6,7,8}) assert(!p.caption(state));
    assert(!p.permitsCompletion() && !p.accept(2,b) && !p.accept(9,a));
    assert(p.accept(2,a) && !p.accept(2,a));
    assert(says(p.caption(2),L"A pensar \u00b7 a\u00e7\u00e3o local aplicada"));
    assert(says(p.caption(3),L"A trabalhar \u00b7 a\u00e7\u00e3o local aplicada"));
    assert(p.permitsCompletion() && says(p.caption(8),L"A\u00e7\u00e3o local conclu\u00edda"));
    assert(p.accept(3,a) && !p.permitsCompletion() && !p.caption(8));
    assert(says(p.caption(6),L"A\u00e7\u00e3o bloqueada; houve efeito local"));
    assert(p.accept(5,a) && !p.accept(2,a) && !p.accept(1,a));
    assert(p.accept(1,b) && !p.applied && !p.blocked && !p.permitsCompletion());
    assert(!p.accept(2,a) && !p.accept(4,a) && !p.accept(1,a));
    assert(p.accept(3,b) && says(p.caption(7),L"A\u00e7\u00e3o bloqueada"));
    p.invalidate(); p.invalidate(); // Stop, then lock: no held evidence remains
    assert(!p.accept(1,b) && !p.accept(2,b) && !p.accept(5,b));
    assert(!p.caption(3) && !p.permitsCompletion());
    assert(p.accept(1,c) && p.accept(2,c) && p.accept(5,c));
    assert(!p.caption(3) && p.caption(8) && !p.accept(3,c));
    assert(p.accept(4,c) && !p.caption(8) && !p.permitsCompletion());
    std::puts("Objective progress fixture passed (turn ownership, local evidence, refusals, Stop, interruption, reset).");
}
