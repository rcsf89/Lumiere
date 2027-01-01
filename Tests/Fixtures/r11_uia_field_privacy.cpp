// Compile/run with a C++20 compiler, no Windows SDK, COM, account, capture or input.
#include "../../Sources/CWinUIA/uia_field_privacy.h"
#include <cstdio>

int main() {
    constexpr int edit = 11, document = 12, label = 13, custom = 14;
    struct Scenario {
        int initial, live; bool known, password, focusKnown, focusable, text, value, secret;
    };
    constexpr Scenario cases[] = {
        {0,edit,false,false,true,false,false,false,true},
        {0,document,false,false,true,false,false,false,true},
        {0,custom,false,false,true,true,false,false,true},
        {0,0,false,false,true,false,false,false,true},
        {label,0,false,false,false,false,false,false,true},
        {custom,0,false,false,true,false,false,false,true},
        {label,0,false,false,true,false,true,false,true},
        {label,0,false,false,true,false,false,true,true},
        {label,0,false,false,true,false,false,false,false},
        {label,0,true,true,true,false,false,false,true},
        {edit,0,true,false,true,true,true,true,false},
        {document,0,true,true,true,true,true,true,true},
        {-1,label,false,false,true,false,false,false,false},
        {999,0,false,false,true,false,false,false,true},
    };
    for (const auto& c : cases) {
        int type=c.initial, resolves=0, descriptions=0, valueReads=0;
        const bool secret = lumiere_uia_field_privacy::classify(type,edit,document,custom,c.known,c.password,
            c.focusKnown,c.focusable,c.text,c.value,[&] { ++resolves; return c.live; },
            [&](int resolved) { ++descriptions; return resolved >= edit && resolved <= custom; });
        if (!secret) ++valueReads;
        if (secret!=c.secret || type!=(c.initial>0 ? c.initial : c.live) ||
            descriptions!=1 || resolves!=(c.initial>0 ? 0 : 1) || valueReads!=(!c.secret ? 1 : 0)) return 1;
    }
    struct Flag { bool success, boolType; int value; bool known, expected; };
    constexpr Flag flags[] = {{true,true,0,true,false}, {true,true,-1,true,true},
        {false,true,0,false,true}, {true,false,0,false,true}, {true,true,1,false,true},
        {true,true,-2,false,true}};
    for (const auto& f : flags) {
        bool output = true;
        if (lumiere_uia_field_privacy::explicitBool(f.success,f.boolType,f.value,output)!=f.known ||
            output!=f.expected) return 2;
    }
    std::puts("20/20 UIA privacy-classification and explicit-flag cases passed.");
}
