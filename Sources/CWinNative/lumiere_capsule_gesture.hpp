#pragma once

#include <cstdint>
#include <string>

// Presentation-bound, single-consumption pointer gesture. The caller supplies only
// Win32 pointer origin, current request validity and actual HWND bounds. Refusal
// remains available without positive hardware evidence; approval never does.
namespace lumiere_capsule {
struct Box {
    long l{}, t{}, r{}, b{};
    bool contains(int x, int y) const { return l < r && t < b && x >= l && x < r && y >= t && y < b; }
    bool operator==(const Box& q) const { return l==q.l && t==q.t && r==q.r && b==q.b; }
};
struct Presentation {
    Box window, approve, reject;
    bool operator==(const Presentation& p) const {
        return window==p.window && approve==p.approve && reject==p.reject;
    }
    int hit(int x, int y) const {
        const bool a=approve.contains(x,y), b=reject.contains(x,y);
        return a==b ? 0 : (a ? 2 : 3); // overlapping or missing hit targets cannot decide
    }
};
class Gesture {
    Presentation shown{};
    std::uint64_t epoch{}, pressedEpoch{};
    std::uint32_t shownAt{}, downAt{};
    std::string id;
    int action{}, device{};
    bool ready{};
    static bool after(std::uint32_t a, std::uint32_t b) {
        const auto d=static_cast<std::uint32_t>(a-b);
        return d!=0 && d<=0x7fffffffu;
    }
public:
    void cancel() { id.clear(); action=0; device=0; }
    void invalidate(std::uint32_t now) { cancel(); ++epoch; shownAt=now; ready=false; }
    void publish(const Presentation& p, std::uint32_t now) {
        if (!ready || !(shown==p)) { invalidate(now); shown=p; ready=true; }
    }
    bool matchesBounds(Box window) const { return shown.window==window; }
    bool armed() const { return action!=0; }
    int hit(int x,int y) const { return shown.hit(x,y); }
    void track(int x,int y) { if (armed() && hit(x,y)!=action) cancel(); }
    bool begin(const std::string& request,int x,int y,int physicalDevice,bool surfaceOwned,std::uint32_t messageTime) {
        const bool duplicate=armed();
        cancel();
        const int a=hit(x,y);
        if (!ready || duplicate || !a || request.empty() || (a==2 && (!physicalDevice || !surfaceOwned)) || !after(messageTime,shownAt)) return false;
        id=request; action=a; pressedEpoch=epoch; device=physicalDevice; downAt=messageTime;
        return true;
    }
    int finish(const std::string& request,int x,int y,int physicalDevice,bool surfaceOwned,std::uint32_t messageTime) {
        const int result=armed() && pressedEpoch==epoch && id==request &&
            (action==3 || (surfaceOwned && device && device==physicalDevice)) &&
            (messageTime==downAt || after(messageTime,downAt)) && action==hit(x,y) ? action : 0;
        cancel();
        return result;
    }
};
} // namespace lumiere_capsule
