// Compile as a standalone C++20 translation unit; no Win32 or device calls.
#include "../../../Sources/CWinNative/lumiere_pointer_layout.h"
#include <limits>
#include <cmath>
#include <cstdlib>
#include <iostream>

using lumiere_pointer::forTarget;

constexpr int displayScale(int x, int y) {
    // Deliberate gap, left display at 150%, upper display at 200%.
    if (x >= -1600 && x < 0 && y >= 0 && y < 900) return 150;
    if (x >= 0 && x < 1600 && y >= -900 && y < 0) return 200;
    if (x >= 0 && x < 1600 && y >= 0 && y < 900) return 100;
    return 0;
}
constexpr bool target(double x, double y, int mode, int size, int px, int py, float scale) {
    const auto r = forTarget(x, y, mode, false, displayScale);
    return r.size == size && r.left + r.size / 2 == px &&
           r.top + r.size / 2 == py && r.scale == scale;
}
static_assert(target(100, 70, 1, 44, 100, 70, 1.0f));
static_assert(target(-801, 300, 2, 66, -801, 300, 1.5f));
static_assert(target(400, -761, 3, 88, 400, -761, 2.0f));
static_assert(target(-1, 300, 1, 66, -1, 300, 1.5f)); // guide straddles the boundary
static_assert(target(0, 300, 1, 44, 0, 300, 1.0f));
static_assert(target(25, -1.75, 1, 88, 25, -1, 2.0f));
static_assert(target(-104.9, 0.9, 3, 66, -104, 0, 1.5f));
static_assert(forTarget(-1, -1, 1, false, displayScale).size == 0); // gap, no primary fallback
constexpr auto fractional = forTarget(-11, -7, 1, false, [](int, int) { return 125; });
static_assert(fractional.size == 56 && fractional.left + 28 == -11 && fractional.top + 28 == -7);
static_assert(forTarget(1, 1, 1, false, [](int, int) {return 80;}).size == 0);
static_assert(forTarget(1, 1, 1, false, [](int, int) {return 501;}).size == 0);

constexpr bool noLookup(double x, double y, int mode, bool stopped) {
    int queries = 0;
    const auto r = forTarget(x, y, mode, stopped, [&queries](int, int) { ++queries; return 100; });
    return !r.size && !queries;
}
static_assert(noLookup(-107, 58, 2, true));   // stopped during a pulse at a negative coordinate
static_assert(noLookup(-107, 58, 0, false));  // queued render after dismissal
static_assert(noLookup(1, 1, 4, false));
static_assert(noLookup(2'000'000'001.0, 1, 1, false));
static_assert(noLookup(1, std::numeric_limits<double>::quiet_NaN(), 1, false));
static_assert(noLookup(-std::numeric_limits<double>::infinity(), 1, 1, false));
// Synthetic colours and coverage only: not a real GDI+ image or a claim
// about arbitrary wallpaper, antialiasing, system palette or physical contrast.
struct RGB { double r,g,b; };
RGB over(RGB front,RGB back,double alpha) {
    return {front.r*alpha+back.r*(1-alpha),front.g*alpha+back.g*(1-alpha),front.b*alpha+back.b*(1-alpha)};
}
double linearChannel(double v) {
    v/=255.0;
    return v<=0.04045 ? v/12.92 : std::pow((v+0.055)/1.055,2.4);
}
double luminance(RGB c) { return 0.2126*linearChannel(c.r)+0.7152*linearChannel(c.g)+0.0722*linearChannel(c.b); }
double contrast(RGB a,RGB b) {
    const double x=luminance(a),y=luminance(b);
    return x>y ? (x+0.05)/(y+0.05) : (y+0.05)/(x+0.05);
}
int main() {
    using namespace lumiere_pointer::artwork;
    unsigned n=0;
    const auto test=[&](bool ok){if(!ok)std::abort();++n;};
    // Same exact physical anchor and existing extent at 100–200%.
    for (const int percent : {100,125,150,175,200}) {
        for (const int mode : {1,3}) {
            const auto layout=forTarget(-321.25,147.9,mode,false,[&](int,int){return percent;});
            const float scale=percent/100.0f;
            const int half=(22*percent+99)/100;
            test(layout.left+half==-321 && layout.top+half==147 && layout.size==2*half && layout.scale==scale);
            test(forTarget(-321,147,mode,true,[&](int,int){return percent;}).size==0);
            if(mode==1) {
                test(guideRadius+guideCasingStroke/2.0f>guideRadius+guideStroke/2.0f);
                test((guideRadius+guideCasingStroke/2.0f)*scale<=half);
            } else {
                for (int i=0;i<3;++i) {
                    const float left=waitDotLeft+i*waitDotSpacing;
                    test((left-waitCasingBorder)*scale>=-half && (left+waitDotDiameter+waitCasingBorder)*scale<=half);
                    test(left-waitCasingBorder+waitCasingDiameter/2.0f==left+waitDotDiameter/2.0f);
                    for (const float wave : {-waitWave,0.0f,waitWave}) {
                        test((wave-waitDotRadius-waitCasingBorder)*scale>=-half && (wave+waitDotRadius+waitCasingBorder)*scale<=half);
                    }
                }
            }
        }
    }
    const RGB casing{casingRed,casingGreen,casingBlue},white{255,255,255},black{0,0,0};
    const auto ringWhite=over(white,casing,guideAlpha/255.0);
    // Original white ring/dots on white had no useful boundary. Full casing
    // and an illustrative 50% covered edge on white have >=3:1 contrast.
    test(contrast(over(white,white,guideAlpha/255.0),white)==1.0);
    test(contrast(casing,white)>3.0);
    test(contrast(over(casing,white,0.5),white)>3.0);
    test(contrast(ringWhite,casing)>3.0);
    test(contrast(white,casing)>3.0);
    test(contrast(ringWhite,black)>3.0);
    test(contrast(white,black)>3.0);
    // Representative system light/dark contrast pair, not system sampling.
    test(contrast(black,white)>3.0 && contrast(white,black)>3.0);
    std::cout << "PASS " << n << " pointer casing/placement/synthetic composited contrast checks (no physical GDI proof)\n";
}