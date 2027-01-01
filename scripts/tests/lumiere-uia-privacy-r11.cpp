#include "uia_privacy_bounds.h"
#include <cassert>
#include <iostream>
using namespace lumiere_uia_bounds;
int main() {
    Pair pair{}; bool privacy = false;
    const double fractional[] = {-5.25,-3.75,4.75,3.125};
    assert(convert(fractional,pair,privacy) && privacy);
    assert(pair.action.left==-6 && pair.action.top==-4 && pair.action.right==-2 && pair.action.bottom==-1);
    assert(pair.privacy.left==-6 && pair.privacy.top==-4 && pair.privacy.right==0 && pair.privacy.bottom==0);
    const double exact[] = {-5,-3,4,3};
    assert(convert(exact,pair,privacy) && privacy);
    assert(pair.action.right==-1 && pair.privacy.right==-1 && pair.privacy.bottom==0);
    const double sliver[] = {0.5,0.5,1.0,1.0};
    assert(convert(sliver,pair,privacy) && privacy && pair.action.right==1 && pair.privacy.right==2);
    const double rounded[] = {1.0,0.0,std::nextafter(1.0,2.0),1.0};
    assert(convert(rounded,pair,privacy) && privacy && pair.privacy.right==3);
    const double zero[] = {0.25,0.25,0,1};
    assert(convert(zero,pair,privacy) && !privacy);
    const double nan[] = {NAN,0,1,1};
    const double huge[] = {1.0e300,0,1,1};
    const double overflow[] = {double(INT32_MAX)-1,0,4,1};
    const double tooWide[] = {double(INT32_MIN),0,double(INT32_MAX)+1,1};
    const double negative[] = {0,0,-1,1};
    assert(!convert(nan,pair,privacy) && !privacy);
    assert(!convert(huge,pair,privacy) && !privacy);
    assert(!convert(overflow,pair,privacy) && !privacy);
    assert(!convert(tooWide,pair,privacy) && !privacy);
    assert(!convert(negative,pair,privacy) && !privacy);
    assert(isFourDoubleArray(1,0,3,sizeof(double)));
    assert(isFourDoubleArray(1,10,13,sizeof(double)));
    assert(!isFourDoubleArray(2,0,3,sizeof(double)));
    assert(!isFourDoubleArray(1,0,2,sizeof(double)));
    assert(!isFourDoubleArray(1,0,4,sizeof(double)));
    assert(!isFourDoubleArray(1,0,3,sizeof(float)));
    assert(!isFourDoubleArray(1,INT32_MAX,INT64_MAX,sizeof(double)));
    std::cout << "20 native geometry/array-shape assertions passed (no COM or desktop)\n";
}
