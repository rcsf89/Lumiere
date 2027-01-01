// Synthetic production-policy tests only. No desktop, HWND, injection or input hooks.
#include "../../Sources/CWinNative/lumiere_capsule_gesture.hpp"
#include <iostream>
#include <cstdlib>

using namespace lumiere_capsule;
int main() {
    int count=0;
    auto expect=[&](bool ok,const char* label) { ++count; if(!ok){ std::cerr<<label<<" failed\n"; std::exit(1); } };
    const Presentation view{{100,200,300,260},{100,10,160,50},{20,10,80,50}};
    const Presentation shift{{101,200,301,260},view.approve,view.reject};
    const Presentation resize{{100,200,301,260},view.approve,view.reject};
    const Presentation relayout{view.window,{101,10,161,50},view.reject};
    Gesture g; g.publish(view,100);
    auto down=[&]{ return g.begin("one",120,20,2,true,200); };
    auto up=[&]{ return g.finish("one",120,20,2,true,201); };
    expect(up()==0,"release without press");
    expect(!g.begin("one",120,20,2,true,99),"old queued down");
    expect(!g.begin("one",120,20,2,true,100),"ambiguous same-tick presentation");
    expect(!g.begin("",120,20,2,true,200),"missing decision");
    expect(!g.begin("one",120,20,0,true,200),"nonphysical down");
    expect(!g.begin("one",90,20,2,true,200),"outside decision");
    expect(down(),"begin approval");
    expect(g.armed(),"no decision on press");
    g.publish(view,200); // a countdown or hover repaint alone does not move a control
    expect(up()==2,"approve on matching release");
    expect(up()==0,"cannot repeat release");
    expect(g.begin("one",25,20,2,true,200) && g.finish("one",25,20,2,true,200)==3,"reject only on matching release");
    expect(g.begin("one",25,20,0,true,200) && g.finish("one",25,20,0,true,201)==3,"accessible refusal without hardware");
    expect(g.begin("one",25,20,0,true,200) && g.finish("one",120,20,2,true,201)==0,"accessible refusal cannot turn into approval");
    expect(g.begin("one",25,20,2,true,200) && g.finish("one",25,20,0,true,201)==3,"safe refusal despite unknown release source");
    expect(down() && g.finish("other",120,20,2,true,201)==0,"replaced id");
    expect(down() && g.finish("one",25,20,2,true,201)==0,"opposite control");
    expect(down() && g.finish("one",160,20,2,true,201)==0,"right exclusive");
    expect(down() && g.finish("one",120,50,2,true,201)==0,"bottom exclusive");
    expect(down() && g.finish("one",120,20,0,true,201)==0,"nonphysical up");
    expect(down() && g.finish("one",120,20,3,true,201)==0,"changed physical device class");
    expect(down() && g.finish("one",120,20,2,true,199)==0,"old up");
    expect(down() && !down() && up()==0,"duplicate down cancels");
    expect(down(),"press before drag");
    g.track(90,20); g.track(120,20); expect(up()==0,"drag out and return");
    for (auto changed : {shift,resize,relayout}) {
        expect(down(),"before geometry change");
        g.publish(changed,170); g.publish(view,180); expect(up()==0,"geometry ABA");
    }
    expect(g.begin("one",25,20,0,true,200),"decline before layout reversal");
    g.publish({view.window,view.reject,view.approve},201);
    expect(g.finish("one",25,20,2,true,202)==0,"relayout cannot turn decline into approval");
    g.publish(view,180);
    expect(g.matchesBounds(view.window) && !g.matchesBounds(shift.window),"actual HWND bounds mismatch");
    expect(down(),"before invalidation"); g.invalidate(190); expect(up()==0,"same id presentation invalidated");
    expect(!down(),"no gesture until successful republication");
    g.publish(view,195);
    expect(!g.begin("one",120,20,2,true,191),"queued while unpublished");
    expect(!g.begin("one",120,20,2,false,200),"approve down covered");
    expect(down() && g.finish("one",120,20,2,false,201)==0,"captured release covered by another window");
    expect(g.begin("one",25,20,0,false,200) && g.finish("one",25,20,0,false,201)==3,"safe refusal independent of positive visibility evidence");
    expect(down(),"before capture loss"); g.cancel(); expect(up()==0,"capture lost");
    expect(down(),"before physical timeout"); g.invalidate(190); expect(up()==0,"deadline cancellation");
    Gesture wrap; wrap.publish(view,0xfffffff0u);
    expect(wrap.begin("new",120,20,2,true,0xfffffff9u) && wrap.finish("new",120,20,2,true,3u)==2,"message ticks wrap");
    Gesture ambiguous; ambiguous.publish({view.window,view.approve,view.approve},1);
    expect(!ambiguous.begin("new",120,20,2,true,2),"overlapping buttons");
    std::cout << count << " synthetic capsule gesture checks passed\n";
}
