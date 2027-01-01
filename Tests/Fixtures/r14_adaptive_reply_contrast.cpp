#include "lumiere_reply_contrast.hpp"
#include <cstdio>
#include <cmath>
using namespace lumiere_reply_contrast;
int main(){
    unsigned count=0;
    const Rgb colors[]={{0,0,0},{255,255,255},{20,35,65},{230,236,245},{200,35,45},{15,130,65},{15,45,220},
        {242,212,90},{128,128,128},{60,60,60},{200,190,185},{74,30,111}};
    for(auto c:colors){
        Samples s;for(int n=0;n<25;n++)s.add(c);
        for(bool glass:{false,true})for(bool dense:{false,true}){
            auto p=choose(s,Presentation::panel,glass,dense,false);
            if(p.bare||p.alpha<232||worstPanelContrast(p)<7.0)return 1;
            const double same=ratio(s.mean(),luminance(p.surface));
            const auto opposite=p.surface.r>128?pairs[p.family].darkSurface:pairs[p.family].lightSurface;
            if(same+0.001<ratio(s.mean(),luminance(opposite)))return 2;
            ++count;
        }
        auto p=choose(s,Presentation::bare,true,false,false);
        if(!p.bare||p.alpha!=0||contrastRatio(p.text,p.halo)<7.0)return 3;
        ++count;
    }
    Samples mix;for(int i=0;i<24;i++)mix.add(i%2?Rgb{255,255,255}:Rgb{0,0,0});
    auto p=choose(mix,Presentation::panel,true,false,false);
    if(p.alpha<246||worstPanelContrast(p)<7.0)return 4;++count;
    auto b=choose(mix,Presentation::bare,false,false,false);if(!b.bare||contrastRatio(b.text,b.halo)<7.0)return 5;++count;
    Samples unavailable;for(bool light:{false,true}){auto q=choose(unavailable,Presentation::panel,true,false,light);if(worstPanelContrast(q)<7.0)return 6;++count;}
    for(int l=0;l<7;l++)for(unsigned i=0;i<3;i++){if(!*menuLabel(l,i))return 7;++count;}
    printf("ADAPTIVE_CONTRAST_PASS %u\n",count);
}
