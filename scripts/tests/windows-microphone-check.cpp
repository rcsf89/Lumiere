// Standalone synthetic test. No COM, devices, application, WASAPI, microphone,
// model, filesystem or provider access. Compile this one file with C++20.
#include "../../Sources/CWinNative/lumiere_microphone_check.h"
#include <cassert>
int main() {
    using namespace std::chrono;
    assert(classifyMicSelection("")==MicSelection::disabled);
    assert(classifyMicSelection("@default")==MicSelection::systemCommunications);
    assert(classifyMicSelection("stale")==MicSelection::exact);
    assert(classifyMicSelection("@DEFAULT")==MicSelection::exact);
    int defaults=0, lookups=0;
    auto system=[&]{ ++defaults; return true; };
    auto exact=[&](const std::string& id){ ++lookups; return id=="device-2"; };
    assert(!resolveMicrophoneChoice("",system,exact) && defaults==0 && lookups==0);
    assert(resolveMicrophoneChoice("device-2",system,exact) && defaults==0 && lookups==1);
    assert(!resolveMicrophoneChoice("unplugged",system,exact) && defaults==0 && lookups==2);
    assert(resolveMicrophoneChoice("@default",system,exact) && defaults==1 && lookups==2);
    const int16_t half[]={16384,-16384};
    auto* bytes=reinterpret_cast<const unsigned char*>(half);
    assert(microphonePacketLevel(bytes,2,false)==5000);
    const int16_t alternating[]={0,-32768};
    assert(microphonePacketLevel(reinterpret_cast<const unsigned char*>(alternating),2,false)==7071);
    assert(microphonePacketLevel(nullptr,100,true)==0);
    assert(microphonePacketLevel(bytes,2,true)==0);
    assert(microphonePacketLevel(nullptr,1,false)==-1);
    assert(microphonePacketLevel(bytes,0,false)==-1);
    assert(microphonePacketLevel(bytes,16001,false)==-1);
    auto gate=std::make_shared<MicrophoneCheckGate>();
    auto t=MicrophoneMeter::Clock::time_point{};
    MicrophoneMeter unavailable(gate,t,gate->epoch.load()); assert(!unavailable.allowed(t));
    gate->allow(true); assert(!unavailable.allowed(t));
    MicrophoneMeter m(gate,t,gate->epoch.load()); assert(m.allowed(t)); assert(m.peak==-1);
    gate->allow(true); assert(m.allowed(t+milliseconds(4999)));
    // No packet and no UI timer event can extend the steady deadline.
    assert(!m.allowed(t+milliseconds(5000)));
    m.level(0); assert(m.latest==0 && m.peak==0);
    m.level(7200); m.level(3); assert(m.latest==3 && m.peak==7200);
    gate->allow(false); assert(!m.allowed(t)); gate->allow(true); assert(!m.allowed(t));
    MicrophoneMeter retry(gate,t,gate->epoch.load()); assert(retry.allowed(t)); retry.stop=true; assert(!retry.allowed(t));

    const auto grant=gate->epoch.load();
    const MicrophoneGrant first{grant,1,2,3,"fake-device-A"};
    MicrophoneGesture click;
    assert(!click.up(first,true,true));                       // WM_COMMAND/BM_CLICK has no press
    click.down(first,false,true); assert(!click.up(first,true,true)); // injected down
    click.down(first,true,true); assert(!click.up(first,false,true)); // injected release
    click.down(first,true,false); assert(!click.up(first,true,true)); // no valid target/foreground
    click.down(first,true,true); assert(!click.up(first,true,false)); // outside/capture loss
    click.down(first,true,true); click.clear(); assert(!click.up(first,true,true)); // focus loss
    click.down(first,true,true); assert(click.up(first,true,true));
    assert(!click.up(first,true,true)); // consume once
    assert(!MicrophoneGesture::key(grant,false,true,false,false));
    assert(!MicrophoneGesture::key(grant,true,false,false,false));
    assert(!MicrophoneGesture::key(grant,true,true,true,false));
    assert(!MicrophoneGesture::key(grant,true,true,false,true));
    assert(MicrophoneGesture::key(grant,true,true,false,false));
    assert(!MicrophoneGesture::key(0,true,true,false,false));

    // The native action dispatcher must invalidate before the Swift action
    // executes. Stop invalidates gesture and existing grant even in an idle
    // shell whose coordinator has not been built. Future gestures can retry.
    MicrophoneMeter live(gate,t,grant); assert(live.allowed(t));
    click.down(first,true,true);
    assert(microphoneActionInvalidates(1,false)); // native Stop
    gate->invalidate();
    assert(!live.allowed(t));
    assert(!click.up(MicrophoneGrant{gate->epoch.load(),1,2,3,"fake-device-A"},true,true)); // old physical press cannot reopen
    MicrophoneMeter oldGrant(gate,t,grant); assert(!oldGrant.allowed(t)); // no implicit new ticket
    const auto fresh=gate->epoch.load();
    assert(MicrophoneGesture::key(fresh,true,true,false,false));
    MicrophoneMeter newGrant(gate,t,fresh); assert(newGrant.allowed(t));
    assert(microphoneActionInvalidates(4,false) && microphoneActionInvalidates(5,false));
    assert(microphoneActionInvalidates(6,false) && microphoneActionInvalidates(9,false));
    assert(microphoneActionInvalidates(10,false) && microphoneActionInvalidates(11,false));
    assert(microphoneActionInvalidates(13,false) && microphoneActionInvalidates(14,false));
    assert(microphoneActionInvalidates(16,true) && !microphoneActionInvalidates(16,false));
    assert(!microphoneActionInvalidates(15,false));
    gate->allow(false); gate->invalidate(); assert(!(gate->epoch.load()&1));
    assert(!newGrant.allowed(t));

    // Reentrant release, close/reopen with reused HWNDs, device changes
    // and a different dialog cannot inherit the original physical grant.
    gate->allow(true);
    const MicrophoneGrant current{gate->epoch.load(),4,5,6,"fixture-A"};
    click.down(current,true,true);
    assert(!click.up(MicrophoneGrant{current.epoch,4,5,6,"fixture-B"},true,true));
    click.down(current,true,true);
    assert(!click.up(MicrophoneGrant{current.epoch,9,10,11,"fixture-A"},true,true));
    click.down(current,true,true);
    assert(click.up(current,true,true));
    { MicrophoneActionFence end(gate); assert(!gate->permits(current.epoch)); }
    assert(!gate->permits(current.epoch)); // re-open even with all HWNDs reused
    assert(!current.same(MicrophoneGrant{gate->epoch.load(),4,5,6,"fixture-A"}));

    // Native callback hands its temporary fence to asynchronously admitted
    // Swift work; true publication during this handoff cannot admit a test.
    auto before=gate->epoch.load();
    {
        MicrophoneActionFence dispatch(gate);
        gate->allow(true);
        assert(!gate->permits(gate->epoch.load()));
        gate->beginAction(); // retained by Swift before the callback returns
        gate->beginAction(); // another admitted operation, both still pending
        assert(gate->actions.load()==3);
    }
    assert(gate->actions.load()==2 && !gate->permits(gate->epoch.load()));
    gate->endAction(); assert(gate->actions.load()==1 && !gate->permits(gate->epoch.load()));
    gate->allow(false); gate->allow(true); // lock/unlock cannot bypass a pending action
    assert(!gate->permits(gate->epoch.load()));
    gate->endAction(); assert(gate->actions.load()==0 && gate->permits(gate->epoch.load()));
    assert(!gate->permits(before)); // later deliberate gesture only

    // Arithmetic never wraps into eligibility; an imbalanced counter is
    // terminally fail-closed but balanced operations remain usable above.
    MicrophoneCheckGate saturated;
    saturated.actions.store(MicrophoneCheckGate::terminalCount-1);
    saturated.beginAction(); saturated.beginAction(); saturated.endAction();
    saturated.allow(true); assert(!saturated.permits(saturated.epoch.load()));
    assert(saturated.actions.load()==MicrophoneCheckGate::terminalCount);
    MicrophoneCheckGate underflow;
    underflow.endAction(); underflow.allow(true);
    assert(!underflow.permits(underflow.epoch.load()));
    MicrophoneCheckGate epochs;
    epochs.epoch.store(MicrophoneCheckGate::terminalEpoch-2);
    epochs.allow(true); epochs.invalidate(); epochs.allow(true);
    assert(epochs.epoch.load()==MicrophoneCheckGate::terminalEpoch);
    assert(!epochs.permits(epochs.epoch.load()));
}