#pragma once
#include <cstddef>
#include <cstdint>
#include <limits>

// Absolute deadlines; actions can change the reading position but can never
// renew the five-minute privacy lease from the first presentation of this answer.
namespace lumiere_reply_reading {
using Tick = std::uint64_t;
constexpr Tick maxLifetime = 300000;
// Native reply-only font choices, including the saved local preference.
constexpr bool validTextSize(int choice) noexcept { return choice>=0 && choice<=4; }
constexpr float textSizeDIP(int choice) noexcept { return choice==1 ? 25.65f : choice==2 ? 31.05f : choice==3 ? 17.50f : choice==4 ? 15.0f : 20.25f; } // 35% larger in all three reading sizes
constexpr int sizeFromRow(int row) noexcept { return row==0 ? 4 : row==1 ? 3 : row==3 ? 1 : row==4 ? 2 : 0; }
constexpr int rowFromSize(int choice) noexcept { return choice==4 ? 0 : choice==3 ? 1 : choice==1 ? 3 : choice==2 ? 4 : 2; }
constexpr Tick add(Tick now, Tick length) noexcept {
    const auto maximum = (std::numeric_limits<Tick>::max)();
    return maximum - now < length ? maximum : now + length;
}
constexpr Tick hardEnd(Tick now) noexcept { return add(now, maxLifetime); }
constexpr Tick readingEnd(Tick now, Tick hard, std::size_t chars) noexcept {
    const Tick span = chars >= 1000 ? 60000 : chars <= 100 ? 6000 : static_cast<Tick>(chars) * 60;
    const auto ideal = add(now, span);
    return ideal < hard ? ideal : hard;
}
constexpr unsigned remaining(Tick now, Tick deadline) noexcept {
    return deadline <= now ? 0u : static_cast<unsigned>(deadline - now > maxLifetime ? maxLifetime : deadline - now);
}

// Redraw/inspection must use the absolute lease too: WM_TIMER can be
// delayed behind a native menu, DPI change, wheel event or a slow renderer.
enum class Lease { current, expired, unavailable };
constexpr Lease presentationLease(Tick now, Tick readUntil, Tick hardUntil, bool allowed) noexcept {
    if (!readUntil || !hardUntil || readUntil>hardUntil || now>=readUntil || now>=hardUntil)
        return Lease::expired;
    return allowed ? Lease::current : Lease::unavailable;
}

// WM_GETTEXT's receiver may supply a smaller UTF-16 buffer than the length
// it queried. Never split a valid surrogate pair at the final copied unit.
// This helper also works with char16_t fixtures on a 32-bit-wchar_t host.
template <class CodeUnit>
constexpr std::size_t textCopyLength(const CodeUnit* text, std::size_t length,
                                     std::size_t bufferUnits) noexcept {
    if (!text || !length || !bufferUnits) return 0;
    const auto limit=bufferUnits-1;
    std::size_t count=limit<length ? limit : length;
    if (count && count<length) {
        const auto first=static_cast<std::uint32_t>(text[count-1]);
        const auto second=static_cast<std::uint32_t>(text[count]);
        if (first>=0xd800 && first<=0xdbff && second>=0xdc00 && second<=0xdfff) --count;
    }
    return count;
}

// Physical pixels only. Both shadow and lower tail are part of the window
// that must fit. A visible pill on another monitor does not change this one.
struct Rect { int left=0, top=0, right=0, bottom=0; };
// Evaluate four corners in physical pixels. Prefer an unobstructed
// reading area and keep the insertion point or pointer clear where possible.
constexpr Rect readingCorner(Rect work, int top, int width, int height,
                             Rect occupied, int focusX, int focusY, int margin) {
    Rect best{};
    std::int64_t bestScore = (std::numeric_limits<std::int64_t>::max)();
    for (int i=0; i<4; ++i) {
        const int x=(i&1) ? work.left+margin : work.right-margin-width;
        const int y=(i&2) ? top : work.bottom-margin-height;
        if (x<work.left || y<top || x+width>work.right || y+height>work.bottom) continue;
        const int l=x>occupied.left ? x : occupied.left;
        const int r=x+width<occupied.right ? x+width : occupied.right;
        const int t=y>occupied.top ? y : occupied.top;
        const int b=y+height<occupied.bottom ? y+height : occupied.bottom;
        std::int64_t score=r>l && b>t ? std::int64_t(r-l)*(b-t) : 0;
        if (focusX>=x-margin && focusX<x+width+margin &&
            focusY>=y-margin && focusY<y+height+margin) score+=std::int64_t(width)*height+1;
        if (score<bestScore) { bestScore=score; best={x,y,x+width,y+height}; }
    }
    return best;
}
static_assert(readingCorner({-1600,0,0,900},100,500,300,{-900,0,0,900},-400,500,10).left==-1590);
static_assert(readingCorner({0,0,1200,800},90,400,280,{},1100,700,10).left==10);
static_assert(readingCorner({0,0,420,340},60,400,270,{},0,0,10).top==60);

struct Layout {
    int workLeft=0,workRight=0,top=0,maxCardWidth=0,maxCardHeight=0,shadow=0,tail=0;
    constexpr bool visible() const { return maxCardWidth>0 && maxCardHeight>0; }
    constexpr int centerLeft(int cardWidth) const {
        return static_cast<int>(static_cast<std::int64_t>(workLeft)+
            (static_cast<std::int64_t>(workRight)-workLeft-cardWidth-2*shadow)/2);
    }
};
constexpr Layout bounds(Rect work,unsigned dpi,Rect pill={}) noexcept {
    // Sanity bound the effective per-monitor DPI and do intermediate
    // subtraction/addition in 64 bits, including negative monitor origins.
    if (dpi<48 || dpi>768) return {};
    const auto px=[dpi](int dip){ return static_cast<int>((dip*dpi)/96); };
    const std::int64_t w=static_cast<std::int64_t>(work.right)-work.left;
    const std::int64_t h=static_cast<std::int64_t>(work.bottom)-work.top;
    if (w<=0 || h<=0) return {};
    std::int64_t top=static_cast<std::int64_t>(work.top)+px(18);
    if (pill.right>pill.left && pill.bottom>pill.top && pill.left<work.right &&
        pill.right>work.left && pill.top<work.bottom && pill.bottom>work.top &&
        pill.bottom>top) top=pill.bottom;
    const int shadow=px(12),tail=px(8),margin=px(4);
    const auto width=w-2LL*(shadow+margin),height=static_cast<std::int64_t>(work.bottom)-top-2LL*shadow-tail-margin;
    const auto preferredHeight=h*3/5;
    const auto maxWidth=width<px(560) ? width : px(560);
    const auto maxHeight=height<preferredHeight ? height : preferredHeight;
    if (maxWidth<=px(36)+1 || maxHeight<=px(28)+px(20) ||
        top>(std::numeric_limits<int>::max)() || maxHeight>(std::numeric_limits<int>::max)()) return {};
    return {work.left,work.right,static_cast<int>(top),static_cast<int>(maxWidth),
            static_cast<int>(maxHeight),shadow,tail};
}
}
