// R14 permission badge presentation only. This file does not read or change
// any system permission. Exact status tokens come from PermissionStatus.rawValue.
#pragma once

#include "lumiere_themes.hpp"
#include <array>
#include <cstddef>
#include <string_view>

namespace lumiere_permissions_ui {
using lumiere_themes::Rgb;
using lumiere_themes::Theme;

enum class Status { unknown, granted, denied, notDetermined, restricted };
inline constexpr std::array<std::string_view,5> kKeys{
    "screenRecording","accessibility","microphone","speechRecognition","inputMonitoring"};
inline constexpr std::array<const char*,5> kNameIds{
    "7d734436d5f0d6d0","337d8f8e868ff944","39aa7e5f1a46a860","c9566ca43bdcc78f","b40b2944d0e8d52f"};

struct Entry { bool present=false; Status status=Status::unknown; };
using Summary = std::array<Entry,kKeys.size()>;

inline std::string_view trim(std::string_view s) {
    constexpr std::string_view spaces=" \t\r\n";
    const auto first=s.find_first_not_of(spaces);
    return first==std::string_view::npos ? std::string_view{} :
        s.substr(first,s.find_last_not_of(spaces)-first+1);
}
inline Status parseStatus(std::string_view s) {
    if (s=="granted") return Status::granted;
    if (s=="denied") return Status::denied;
    if (s=="notDetermined") return Status::notDetermined;
    if (s=="restricted") return Status::restricted;
    return Status::unknown;
}
inline Summary parseSummary(std::string_view remaining) {
    Summary out{};
    // Always consume a segment before examining it, even for an unknown key.
    // An absent permission is absent, not a grant or denial.
    while (!remaining.empty()) {
        const auto comma=remaining.find(',');
        const auto part=remaining.substr(0,comma);
        remaining=comma==std::string_view::npos ? std::string_view{} : remaining.substr(comma+1);
        const auto colon=part.find(':');
        if (colon==std::string_view::npos) continue;
        const auto key=trim(part.substr(0,colon));
        const auto state=parseStatus(trim(part.substr(colon+1)));
        for (std::size_t i=0;i<kKeys.size();++i) if (key==kKeys[i]) {
            auto& e=out[i];
            // Inconsistent duplicate reports must never be shown as granted.
            if (!e.present) e={true,state};
            else if (e.status!=state) e.status=Status::unknown;
            break;
        }
    }
    return out;
}

// Same seven language positions as the existing interface catalogue.
inline constexpr const wchar_t* kStatusLabels[5][7]={
    {L"Desconhecida",L"Unknown",L"Desconocido",L"Inconnue",L"Unbekannt",L"\u4e0d\u660e",L"\u672a\u77e5"},
    {L"Concedida",L"Granted",L"Concedido",L"Accord\u00e9e",L"Erlaubt",L"\u8a31\u53ef\u6e08\u307f",L"\u5df2\u6388\u4e88"},
    {L"Negada",L"Denied",L"Denegado",L"Refus\u00e9e",L"Verweigert",L"\u62d2\u5426",L"\u5df2\u62d2\u7edd"},
    {L"Por definir",L"Not determined",L"Sin definir",L"Non d\u00e9finie",L"Nicht festgelegt",L"\u672a\u8a2d\u5b9a",L"\u672a\u786e\u5b9a"},
    {L"Restrita",L"Restricted",L"Restringido",L"Restreinte",L"Eingeschr\u00e4nkt",L"\u5236\u9650\u3042\u308a",L"\u53d7\u9650\u5236"}
};
inline const wchar_t* statusLabel(Status s,int language) {
    const auto i=static_cast<int>(s);
    return kStatusLabels[(i>=0 && i<5)?i:0][(language>=0 && language<7)?language:0];
}

inline Rgb blend(Rgb fg,Rgb bg,unsigned alpha) {
    const auto mix=[alpha](unsigned f,unsigned b) {
        return static_cast<std::uint8_t>((f*alpha+b*(255-alpha)+127)/255);
    };
    return {mix(fg.r,bg.r),mix(fg.g,bg.g),mix(fg.b,bg.b)};
}
struct BadgeColors { Rgb dot,fill,text,border; };
inline BadgeColors colors(const Theme& theme,Status state) {
    // Opaque tinted badge over the actual theme surface. Contrasts survive
    // Settings' existing minimum compositor alpha under bright/dark desktops.
    const bool light=lumiere_themes::luminance(theme.surface)>0.45;
    Rgb dot;
    switch (state) {
        case Status::granted: dot=light ? Rgb{0x14,0x53,0x2d}:Rgb{0x4a,0xde,0x80}; break;
        case Status::denied: dot=light ? Rgb{0x99,0x1b,0x1b}:Rgb{0xfd,0xa4,0xaf}; break;
        case Status::notDetermined:
        case Status::restricted: dot=light ? Rgb{0x78,0x35,0x0f}:Rgb{0xfb,0xbf,0x24}; break;
        default: dot=light ? Rgb{0x33,0x41,0x55}:Rgb{0x94,0xa3,0xb8}; break;
    }
    return {dot,blend(dot,theme.surface,26),theme.foreground,blend(dot,theme.surface,105)};
}

// Flow a bounded number of badges using the native renderer's measured
// sizes. No overlapping rows or fixed-height assumption; wrapping text is
// reflected in the measured height. All dimensions are physical pixels.
struct Size { int w=0,h=0; };
struct Box { int x=0,y=0,w=0,h=0; };
struct Flow { std::array<Box,kKeys.size()> boxes{}; int height=0; };
inline Flow layout(const std::array<Size,kKeys.size()>& sizes,std::size_t count,
                   int width,int gapX,int gapY) {
    Flow out{};
    if (width<1) return out;
    int x=0,y=0,rowHeight=0;
    for (std::size_t i=0;i<count && i<sizes.size();++i) {
        const int w=sizes[i].w>width?width:(sizes[i].w>0?sizes[i].w:1);
        const int h=sizes[i].h>0?sizes[i].h:1;
        if (x>0 && w>width-x) { x=0; y+=rowHeight+gapY; rowHeight=0; }
        out.boxes[i]={x,y,w,h};
        x+=w+gapX;
        if (h>rowHeight) rowHeight=h;
        out.height=y+rowHeight;
    }
    return out;
}
} // namespace lumiere_permissions_ui
