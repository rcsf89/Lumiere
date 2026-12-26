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
    MicrophoneMeter unavailable(gate,t); assert(!unavailable.allowed(t));
    gate->allow(true); assert(!unavailable.allowed(t));
    MicrophoneMeter m(gate,t); assert(m.allowed(t)); assert(m.peak==-1);
    gate->allow(true); assert(m.allowed(t+milliseconds(4999)));
    // No packet and no UI timer event can extend the steady deadline.
    assert(!m.allowed(t+milliseconds(5000)));
    m.level(0); assert(m.latest==0 && m.peak==0);
    m.level(7200); m.level(3); assert(m.latest==3 && m.peak==7200);
    gate->allow(false); assert(!m.allowed(t)); gate->allow(true); assert(!m.allowed(t));
    MicrophoneMeter retry(gate,t); assert(retry.allowed(t)); retry.stop=true; assert(!retry.allowed(t));
}
