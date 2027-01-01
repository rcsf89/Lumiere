#include "uia_media_slider_receipt.h"
#include <cassert>
#include <limits>
#include <iostream>

int main() {
    using namespace media_slider;
    int tests = 0;
    auto expect = [&](bool result) { assert(result); ++tests; };
    const lumiere_uia_media_slider_reading before{60,0,300,5,20,100,320,105,1};
    expect(valid(before));
    expect(sameBaseline(before,before));
    auto now=before; now.handle_generation=2; expect(!sameBaseline(before,now));
    now=before; now.left=21; expect(!sameBaseline(before,now));
    now=before; now.value=60.25; expect(!sameBaseline(before,now));
    now=before; now.maximum=301; expect(!sameBaseline(before,now));
    now=before; now.small_change=6; expect(!sameBaseline(before,now));
    now=before; now.minimum=1; expect(!sameBaseline(before,now));
    now=before; now.value=std::numeric_limits<double>::quiet_NaN(); expect(!valid(now));
    now=before; now.maximum=std::numeric_limits<double>::infinity(); expect(!valid(now));
    now=before; now.small_change=1; expect(!valid(now));
    now=before; now.maximum=100; expect(!valid(now));
    now=before; now.minimum=-1; expect(!valid(now));
    now=before; now.bottom=now.top; expect(!valid(now));
    now=before; now.handle_generation=0; expect(!valid(now));
    expect(safeStep(before,1,65,70));
    expect(safeStep(before,0,55,50));
    expect(safeStep(before,1,65,65));
    expect(!safeStep(before,1,65,63));
    expect(!safeStep(before,0,55,57));
    expect(!safeStep(before,1,60,70));
    expect(!safeStep(before,1,70,70));
    expect(!safeStep(before,0,65,70));
    expect(!safeStep(before,2,65,70));
    expect(!safeStep(before,1,65,301));
    now=before; now.value=298; expect(!safeStep(now,1,300,300));
    std::cout << "typed media slider: " << tests << " portable C++ assertions passed\n";
}
