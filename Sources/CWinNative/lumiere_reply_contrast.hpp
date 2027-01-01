#pragma once
#include "lumiere_themes.hpp"
#include <algorithm>
#include <array>
#include <cstdint>

namespace lumiere_reply_contrast {
using Rgb=lumiere_themes::Rgb;
using lumiere_themes::luminance;
using lumiere_themes::contrastRatio;

// The only desktop-derived state retained for the current response: a small
// aggregate of colour and luminance. No frame, text, coordinates or image is
// retained, logged or sent. It is reset when the response is hidden.
struct Samples {
    unsigned count=0, red=0, green=0, blue=0;
    double sum=0, minLum=1, maxLum=0;
    void add(Rgb c) noexcept {
        if (count>=25) return;
        ++count; red+=c.r; green+=c.g; blue+=c.b;
        const double l=luminance(c);
        sum+=l; minLum=(std::min)(minLum,l);maxLum=(std::max)(maxLum,l);
    }
    bool usable() const noexcept { return count>=5; }
    double mean() const noexcept {return count?sum/count:0;}
};
enum class Presentation : unsigned { panel=0, bare=1 };
struct Pair { Rgb darkSurface,lightSurface,darkText,lightText; };
inline constexpr std::array<Pair,4> pairs{{
    // Deliberately tinted, not only white and black. Deep ink / pale text.
    {{18,29,44},{240,247,255},{13,32,55},{224,245,255}},  // neutral blue
    {{13,36,35},{232,252,247},{9,44,40},{215,255,242}},   // teal
    {{35,20,47},{251,240,255},{45,18,60},{248,230,255}},  // violet
    {{43,28,12},{255,247,226},{55,29,8},{255,240,194}}    // warm gold
}};
struct Palette { Rgb surface,text,halo,border; std::uint8_t alpha; bool bare; unsigned family; };
inline double ratio(double a,double b) noexcept {
    return ((std::max)(a,b)+0.05)/((std::min)(a,b)+0.05);
}
inline Rgb composite(Rgb s,Rgb bg,unsigned alpha) noexcept {
    auto c=[alpha](unsigned v,unsigned b){return static_cast<std::uint8_t>((v*alpha+b*(255-alpha)+127)/255);};
    return {c(s.r,bg.r),c(s.g,bg.g),c(s.b,bg.b)};
}
inline double worstPanelContrast(const Palette& p) noexcept {
    const double a=luminance(composite(p.surface,{0,0,0},p.alpha));
    const double b=luminance(composite(p.surface,{255,255,255},p.alpha));
    const double l=luminance(p.text);
    return l>=a && l<=b ? 1.0 : (std::min)(ratio(l,a),ratio(l,b));
}
inline unsigned family(const Samples& s) noexcept {
    if (!s.usable()) return 0;
    unsigned hi=(std::max)({s.red,s.green,s.blue}),lo=(std::min)({s.red,s.green,s.blue});
    if (hi-lo<24*s.count) return 0;
    if (s.red==hi) return 1;    // warm backdrop -> cool ink
    if (s.green==hi) return 2;  // green backdrop -> violet ink
    return 3;                  // blue backdrop -> warm ink
}
inline Palette choose(const Samples& s,Presentation mode,bool glass,bool dense,bool fallbackLight) noexcept {
    unsigned f=family(s);const auto& p=pairs[f];
    bool darkPanel=!fallbackLight, darkText=fallbackLight;
    if(s.usable()){
        const double l=s.mean();
        // Compare both candidate surfaces against the sampled desktop. A
        // bright desktop receives a dark card; a dark desktop a light card.
        darkPanel=ratio(l,luminance(p.darkSurface))>=ratio(l,luminance(p.lightSurface));
        // Bare letters contrast directly with the desktop, with an opposite
        // colour halo for heterogeneous background pixels.
        darkText=ratio(l,luminance(p.darkText))>=ratio(l,luminance(p.lightText));
    }
    if(mode==Presentation::bare){
        const auto text=darkText?p.darkText:p.lightText;
        const auto halo=darkText?p.lightText:p.darkText;
        return {{0,0,0},text,halo,halo,0,true,f};
    }
    const auto surface=darkPanel?p.darkSurface:p.lightSurface;
    const auto text=darkPanel?p.lightText:p.darkText;
    unsigned alpha=glass?(dense?246:232):255;
    if(s.usable() && s.maxLum-s.minLum>0.42)alpha=(std::max)(alpha,246u);
    Palette result{surface,text,darkPanel?p.darkText:p.lightText,text,static_cast<std::uint8_t>(alpha),false,f};
    // Ensure text remains readable even if the desktop changes behind the
    // answer after selection. Both extreme backdrops are considered, not
    // just the sampled average, and opacity can only increase.
    while(result.alpha<255 && worstPanelContrast(result)<7.0)
        result.alpha=static_cast<std::uint8_t>((std::min)(255u,unsigned(result.alpha)+4u));
    return result;
}
inline const wchar_t* menuLabel(int lang,unsigned option) noexcept {
    // Row order follows the native seven-locale wire table.
    static constexpr const wchar_t* labels[7][3]={
        {L"Fundo da resposta",L"Com fundo adaptativo",L"S\u00f3 texto sem fundo"},
        {L"Answer background",L"Adaptive background",L"Text only, no background"},
        {L"Fondo de respuesta",L"Fondo adaptativo",L"Solo texto, sin fondo"},
        {L"Fond de la r\u00e9ponse",L"Fond adaptatif",L"Texte seul, sans fond"},
        {L"Antwort-Hintergrund",L"Adaptiver Hintergrund",L"Nur Text, ohne Hintergrund"},
        {L"\u56de\u7b54\u306e\u80cc\u666f",L"\u9069\u5fdc\u80cc\u666f",L"\u80cc\u666f\u306a\u3057\u306e\u30c6\u30ad\u30b9\u30c8"},
        {L"\u56de\u590d\u80cc\u666f",L"\u81ea\u9002\u5e94\u80cc\u666f",L"\u4ec5\u6587\u5b57\uff0c\u65e0\u80cc\u666f"}
    };
    return labels[lang>=0&&lang<7?lang:0][option<3?option:0];
}
}
