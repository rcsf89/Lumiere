#include "../../Sources/CWinUIA/uia_walk_budget.h"
#include <cassert>
#include <cstdio>
using namespace lumiere_uia_walk_budget;
int main() {
    int value=-1;
    assert(visits(200,0,value) && value==4500);
    assert(visits(20'000,0,value) && value==400'500);
    assert(visits(1500,100,value) && value==30'600);
    assert(!visits(0,0,value));
    assert(!visits(-1,0,value));
    assert(!visits(20,-1,value));
    const int last=(INT_MAX-500)/20;
    assert(visits(last,0,value) && value==last*20+500);
    assert(!visits(last+1,0,value));
    assert(!visits(INT_MAX,0,value));
    assert(visits(1,INT_MAX-520,value) && value==INT_MAX);
    assert(!visits(1,INT_MAX-519,value));
    assert(!visits(last,20,value));
    assert(extendElements(20'000,1500,value) && value==21'500);
    assert(extendElements(static_cast<size_t>(INT_MAX-1),1,value) && value==INT_MAX);
    assert(!extendElements(static_cast<size_t>(INT_MAX),1,value));
    assert(!extendElements(static_cast<size_t>(INT_MAX)+1,1,value));
    assert(!extendElements(0,0,value));
    assert(!extendElements(0,-1,value));
    std::puts("18/18 checked UIA budget boundary assertions passed (no COM).");
}
