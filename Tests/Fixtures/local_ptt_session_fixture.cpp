// Synthetic key proof, epochs, samples, times and recogniser; no Win32 or device.
#include "../../Sources/CWinNative/lumiere_ptt_session.h"
#include <cstdio>
using Job=lumiere::PttSession;
using Key=Job::Key;
int main() {
    int passed=0;
#define CHECK(x) do { if(!(x)) { std::fprintf(stderr,"failed at line %d\n",__LINE__);return 1; } ++passed; } while(0)
    const Key key{true,true,true,false}; bool active=true;
    const std::int16_t data[]={4,1024,-1024}; auto gate=[&]{return active;};
    auto decoder=[](const std::int16_t* p,std::size_t n){return p && n==3 && p[1]==1024 ? "resultado":"erro";};
    CHECK(!Job::modelQualified(-1)); CHECK(!Job::modelQualified(0));
    CHECK(!Job::modelQualified(1)); CHECK(!Job::modelQualified(2)); CHECK(!Job::modelQualified(9000));
    lumiere::PttKeyPair kp; constexpr std::uintptr_t down=0x39ULL<<16, up=down|(3ULL<<30);
    CHECK(!kp.down(down,false,true)); CHECK(!kp.down(down,true,false)); CHECK(!kp.down(0,true,true));
    CHECK(!kp.down(down|(1ULL<<30),true,true)); CHECK(!kp.up(up,true,true));
    CHECK(kp.down(down,true,true)); CHECK(!kp.up(up^(1ULL<<24),true,true));
    CHECK(kp.down(down,true,true)); CHECK(!kp.up(up^(1ULL<<16),true,true));
    CHECK(kp.down(down,true,true)); CHECK(!kp.up(up,false,true));
    CHECK(kp.down(down,true,true)); CHECK(!kp.up(up,true,false));
    CHECK(kp.down(down,true,true)); kp.cancel(); CHECK(!kp.up(up,true,true));
    CHECK(kp.down(down,true,true)); CHECK(kp.up(up,true,true)); CHECK(!kp.up(up,true,true));
    std::string draft; Job ok(3,key,1,gate);
    CHECK(ok.live(2)); CHECK(ok.packet(3,data,3)); CHECK(!ok.takeDraft(draft));
    CHECK(ok.release(key,4)); CHECK(!ok.release(key,4)); CHECK(!ok.packet(5,data,3));
    CHECK(!ok.live(6)); ok.decode(decoder); CHECK(ok.takeDraft(draft)); CHECK(draft=="resultado");
    CHECK(!ok.takeDraft(draft)); draft.clear();
    Job held(3,key,10,gate); CHECK(held.packet(11,data,3)); held.cancel();
    CHECK(!held.release(key,12)); CHECK(!held.takeDraft(draft));
    Job expired(3,key,1,gate); CHECK(expired.packet(2,data,3)); CHECK(!expired.release(key,10001));
    Job changed(3,key,1,gate); CHECK(changed.packet(2,data,3)); active=false; CHECK(!changed.live(3)); active=true;
    CHECK(!changed.release(key,4));
    Job lockDuring(3,key,1,gate); CHECK(lockDuring.packet(2,data,3)); CHECK(lockDuring.release(key,4));
    lockDuring.decode([&](auto*,auto){lockDuring.cancel();return "obsolete";}); CHECK(!lockDuring.takeDraft(draft));
    Job lockAfter(3,key,1,gate); CHECK(lockAfter.packet(2,data,3)); CHECK(lockAfter.release(key,4));
    lockAfter.decode(decoder); active=false; CHECK(!lockAfter.takeDraft(draft)); active=true; CHECK(!lockAfter.takeDraft(draft));
    Job injected(3,{true,false,true,false},1,gate); CHECK(!injected.live(1)); CHECK(!injected.packet(2,data,3));
    Job releaseInjected(3,key,1,gate); CHECK(releaseInjected.packet(2,data,3));
    CHECK(!releaseInjected.release({true,false,true,false},3)); CHECK(!releaseInjected.release(key,4));
    Job none(3,key,1,gate); CHECK(!none.release(key,4));
    Job revoked(3,key,1,gate); CHECK(revoked.packet(2,data,3)); CHECK(revoked.release(key,3));
    active=false; unsigned calls=0; revoked.decode([&](auto*,auto){++calls;return "no";});
    CHECK(calls==0); CHECK(!revoked.takeDraft(draft)); active=true;
    Job over(3,key,1,gate); CHECK(!over.packet(2,data,160001)); CHECK(!over.release(key,3));
    Job longText(3,key,1,gate); CHECK(longText.packet(2,data,3)); CHECK(longText.release(key,4));
    longText.decode([](auto*,auto){return std::string(16385,'x');});CHECK(!longText.takeDraft(draft));
    Job nul(3,key,1,gate); CHECK(nul.packet(2,data,3)); CHECK(nul.release(key,4));
    nul.decode([](auto*,auto){return std::string("abc\0def",7);}); CHECK(!nul.takeDraft(draft));
    std::printf("local PTT: %d synthetic checks passed; zero devices, network or real model\n",passed);
}
