// lumiere_themes.hpp - The nine Lumiere UI themes (proposals C-K) as native,
// portable data. No windows.h: this header is compiled by the portable
// fixture on Linux and by win_ui.cpp on Windows.
//
// Honest Win32 mapping: GDI/GDI+ has no backdrop blur. Themes that ask for
// frosted glass (C/F/G/H/J) are rendered as pre-composited translucent alpha
// surfaces with a guaranteed minimum opacity (see minOpacity) so text stays
// legible over any desktop; true Acrylic would need DWM composition and is
// NOT claimed here. Decorative effects (I nucleus glow, J hue rotation)
// never sit under text: text always rests on the theme's fixed surface
// colour, which is what the contrast ratios below are computed against.
#pragma once

#include <array>
#include <cmath>
#include <cstdint>
#include <string_view>

namespace lumiere_themes {

struct Rgb {
    std::uint8_t r, g, b;
    constexpr std::uint32_t colorRef() const {  // Win32 COLORREF layout
        return static_cast<std::uint32_t>(r) |
               (static_cast<std::uint32_t>(g) << 8) |
               (static_cast<std::uint32_t>(b) << 16);
    }
};

enum class ThemeId : int {
    vidroLiquido = 0,  // C
    instrumento = 1,   // D
    origami = 2,       // E
    holograma = 3,     // F
    auroraViva = 4,    // G
    vision = 5,        // H
    nucleo = 6,        // I
    prisma = 7,        // J
    vazio = 8,         // K
};
inline constexpr int kThemeCount = 9;
inline constexpr ThemeId kDefaultTheme = ThemeId::vidroLiquido;

enum class BlurMode { none, alphaApproximation, veilShadow };

struct Theme {
    ThemeId id;
    const char* key;        // persisted identifier
    const wchar_t* name;    // selector label (proper name, not localised)
    Rgb background;         // fixed surface text rests on
    Rgb surface;            // card / panel
    Rgb foreground;         // primary text
    Rgb secondary;          // secondary text (>=4.5:1 on background too)
    Rgb accent;
    Rgb accent2;            // decorative only, never under text
    Rgb border;
    Rgb focusRing;          // visible focus, per theme (Garu correction)
    int focusRingPx;        // ring thickness at 96 DPI, >=2
    int focusOffsetPx;      // gap between control and ring
    int cornerRadiusPx;
    int minOpacityPercent;  // slider floor: text legibility guarantee
    int defaultOpacityPercent;
    BlurMode blur;
    const wchar_t* fontFamily;
    int motionFastMs, motionBaseMs, motionSlowMs;
    bool decorativeAnimation;  // I glow / J hue-rotate / G gradient drift
    const char* win32Note;     // honest cost/limitation
};

// Risk confirmation is ALWAYS this opaque pair, in every theme: never
// translucent, never hue-rotated, never animated (Garu + proposal rule).
inline constexpr Rgb kRiskBackground{0x7F, 0x1D, 0x1D};
inline constexpr Rgb kRiskForeground{0xFF, 0xF7, 0xED};

inline constexpr std::array<Theme, kThemeCount> kThemes{{
    {ThemeId::vidroLiquido, "vidro-liquido", L"C · Vidro Líquido",
     {0x1B,0x24,0x33},{0x24,0x31,0x44},{0xF2,0xF6,0xFB},{0xC3,0xD2,0xE4},
     {0x6E,0xC3,0xF5},{0xA7,0x8B,0xFA},{0x3D,0x4F,0x68},{0x8F,0xD8,0xFF},3,2,20,
     78,88,BlurMode::alphaApproximation,L"Segoe UI Variable Text",140,260,420,true,
     "alpha pre-composited; true frosted blur needs DWM Acrylic (not claimed)"},
    {ThemeId::instrumento, "instrumento", L"D · Instrumento",
     {0x18,0x18,0x1A},{0x21,0x21,0x24},{0xF5,0xF0,0xE6},{0xCF,0xC8,0xB8},
     {0xF5,0xB0,0x41},{0xE0,0x5A,0x3A},{0x3A,0x3A,0x3E},{0xFF,0xC4,0x66},3,2,8,
     100,100,BlurMode::none,L"Cascadia Mono",90,160,260,false,
     "cheapest dark theme; opaque GDI, LED/VU drawn as flat rects"},
    {ThemeId::origami, "origami", L"E · Origami",
     {0xFA,0xF6,0xEE},{0xFF,0xFC,0xF5},{0x2B,0x26,0x20},{0x55,0x4C,0x40},
     {0xB3,0x3A,0x2E},{0x2E,0x6E,0x8E},{0xDD,0xD2,0xBE},{0x8E,0x2A,0x20},3,2,4,
     100,100,BlurMode::none,L"Segoe UI Variable Text",140,240,380,true,
     "opaque paper; folds are flat polygons, no blur needed"},
    {ThemeId::holograma, "holograma", L"F · Holograma",
     {0x0A,0x12,0x22},{0x10,0x1C,0x33},{0xE8,0xF6,0xFF},{0xA9,0xC8,0xE8},
     {0x22,0xD3,0xEE},{0xF0,0x6E,0xC8},{0x1E,0x3A,0x5C},{0x67,0xE8,0xF9},3,2,14,
     82,90,BlurMode::alphaApproximation,L"Segoe UI Variable Text",120,240,400,true,
     "neon grid pre-rendered lines; translucency is alpha only"},
    {ThemeId::auroraViva, "aurora-viva", L"G · Aurora Viva",
     {0x14,0x1E,0x2E},{0x1D,0x2B,0x40},{0xF4,0xF8,0xFF},{0xC2,0xD4,0xEC},
     {0x5E,0xEA,0xD4},{0xA7,0x8B,0xFA},{0x33,0x47,0x63},{0x7D,0xF0,0xDC},3,2,22,
     80,88,BlurMode::alphaApproximation,L"Segoe UI Variable Text",160,300,520,true,
     "gradient drift pre-rendered; backdrop-saturate has no GDI equivalent"},
    {ThemeId::vision, "vision", L"H · Vision",
     {0xF5,0xF5,0xF7},{0xFF,0xFF,0xFF},{0x1D,0x1D,0x1F},{0x48,0x48,0x4E},
     {0x00,0x63,0xCC},{0x7D,0x4A,0xC8},{0xD8,0xD8,0xDE},{0x00,0x63,0xCC},3,2,24,
     86,94,BlurMode::alphaApproximation,L"Segoe UI Variable Text",140,260,420,true,
     "frosted white approximated with high-alpha surface; no real blur"},
    {ThemeId::nucleo, "nucleo", L"I · Núcleo",
     {0x0D,0x0F,0x1A},{0x16,0x19,0x2B},{0xF2,0xF4,0xFF},{0xBC,0xC4,0xE6},
     {0x8B,0x9C,0xFF},{0xFF,0x8A,0x5C},{0x2A,0x30,0x4D},{0xB4,0xC0,0xFF},3,2,26,
     88,94,BlurMode::alphaApproximation,L"Segoe UI Variable Text",160,320,600,true,
     "sphere/glow decorative only, frame budget capped; highest GPU cost"},
    {ThemeId::prisma, "prisma", L"J · Prisma",
     {0xF3,0xF1,0xFA},{0xFF,0xFE,0xFF},{0x24,0x20,0x38},{0x4C,0x46,0x66},
     {0x5B,0x3D,0xC8},{0xD8,0x4A,0x8E},{0xD9,0xD3,0xEC},{0x4A,0x2E,0xB8},3,2,18,
     88,95,BlurMode::alphaApproximation,L"Segoe UI Variable Text",140,280,480,true,
     "hue-rotate ONLY on decorative prism; text on fixed milky crystal"},
    {ThemeId::vazio, "vazio", L"K · Vazio",
     {0x05,0x05,0x07},{0x0C,0x0C,0x10},{0xFA,0xFA,0xF8},{0xC9,0xC9,0xC4},
     {0xFF,0xD9,0x8A},{0x8A,0xB8,0xFF},{0x26,0x26,0x2C},{0xFF,0xE3,0xA8},3,3,0,
     92,96,BlurMode::veilShadow,L"Segoe UI Variable Display",180,360,640,true,
     "veil/shadow layer over desktop is mandatory, else black stage only"},
}};

inline const Theme& themeById(ThemeId id) {
    const int i = static_cast<int>(id);
    return kThemes[(i >= 0 && i < kThemeCount) ? i : static_cast<int>(kDefaultTheme)];
}
// Persisted selection: unknown/invalid values fall back to the default.
inline ThemeId themeFromKey(std::string_view key) {
    for (const auto& t : kThemes) if (key == t.key) return t.id;
    return kDefaultTheme;
}
inline ThemeId themeFromIndex(long long index) {
    return (index >= 0 && index < kThemeCount) ? static_cast<ThemeId>(index)
                                               : kDefaultTheme;
}

// Theme names follow the ACTIVE interface language (Rui, 2026-12-31).
// Language order matches lumiere_interface::kLanguageWires:
// pt-PT, en, es-ES, fr-FR, de-DE, ja-JP, zh-CN. Fallback is pt-PT (0).
inline constexpr int kThemeLanguageCount = 7;
inline constexpr const wchar_t* kThemeNames[kThemeCount][kThemeLanguageCount] = {
    {L"C \u00b7 Vidro L\u00edquido", L"C \u00b7 Liquid Glass", L"C \u00b7 Cristal L\u00edquido", L"C \u00b7 Verre Liquide", L"C \u00b7 Fl\u00fcssiges Glas", L"C \u00b7 \u30ea\u30ad\u30c3\u30c9\u30b0\u30e9\u30b9", L"C \u00b7 \u6db2\u6001\u73bb\u7483"},
    {L"D \u00b7 Instrumento", L"D \u00b7 Instrument", L"D \u00b7 Instrumento", L"D \u00b7 Instrument", L"D \u00b7 Instrument", L"D \u00b7 \u30a4\u30f3\u30b9\u30c8\u30a5\u30eb\u30e1\u30f3\u30c8", L"D \u00b7 \u4eea\u5668"},
    {L"E \u00b7 Origami", L"E \u00b7 Origami", L"E \u00b7 Origami", L"E \u00b7 Origami", L"E \u00b7 Origami", L"E \u00b7 \u6298\u308a\u7d19", L"E \u00b7 \u6298\u7eb8"},
    {L"F \u00b7 Holograma", L"F \u00b7 Hologram", L"F \u00b7 Holograma", L"F \u00b7 Hologramme", L"F \u00b7 Hologramm", L"F \u00b7 \u30db\u30ed\u30b0\u30e9\u30e0", L"F \u00b7 \u5168\u606f\u56fe"},
    {L"G \u00b7 Aurora Viva", L"G \u00b7 Living Aurora", L"G \u00b7 Aurora Viva", L"G \u00b7 Aurore Vivante", L"G \u00b7 Lebendige Aurora", L"G \u00b7 \u751f\u304d\u308b\u30aa\u30fc\u30ed\u30e9", L"G \u00b7 \u6d3b\u6781\u5149"},
    {L"H \u00b7 Vision", L"H \u00b7 Vision", L"H \u00b7 Visi\u00f3n", L"H \u00b7 Vision", L"H \u00b7 Vision", L"H \u00b7 \u30d3\u30b8\u30e7\u30f3", L"H \u00b7 \u613f\u666f"},
    {L"I \u00b7 N\u00facleo", L"I \u00b7 Nucleus", L"I \u00b7 N\u00facleo", L"I \u00b7 Noyau", L"I \u00b7 Kern", L"I \u00b7 \u6838", L"I \u00b7 \u6838\u5fc3"},
    {L"J \u00b7 Prisma", L"J \u00b7 Prism", L"J \u00b7 Prisma", L"J \u00b7 Prisme", L"J \u00b7 Prisma", L"J \u00b7 \u30d7\u30ea\u30ba\u30e0", L"J \u00b7 \u68f1\u955c"},
    {L"K \u00b7 Vazio", L"K \u00b7 Void", L"K \u00b7 Vac\u00edo", L"K \u00b7 Vide", L"K \u00b7 Leere", L"K \u00b7 \u865a\u7a7a", L"K \u00b7 \u865a\u7a7a"}};
inline constexpr const wchar_t* kThemeSelectorLabel[kThemeLanguageCount] = {
    L"Tema da interface", L"Interface theme", L"Tema de la interfaz", L"Th\u00e8me de l'interface", L"Oberfl\u00e4chenthema", L"\u30a4\u30f3\u30bf\u30fc\u30d5\u30a7\u30fc\u30b9\u306e\u30c6\u30fc\u30de", L"\u754c\u9762\u4e3b\u9898"};
inline const wchar_t* themeName(ThemeId id, int languageIndex) {
    const int lang = (languageIndex >= 0 && languageIndex < kThemeLanguageCount)
                         ? languageIndex : 0;
    return kThemeNames[static_cast<int>(themeById(id).id)][lang];
}
inline const wchar_t* themeSelectorLabel(int languageIndex) {
    const int lang = (languageIndex >= 0 && languageIndex < kThemeLanguageCount)
                         ? languageIndex : 0;
    return kThemeSelectorLabel[lang];
}

// WCAG relative luminance / contrast ratio.
inline double luminance(Rgb c) {
    auto lin = [](std::uint8_t v) {
        const double s = v / 255.0;
        return s <= 0.03928 ? s / 12.92 : std::pow((s + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}
inline double contrastRatio(Rgb a, Rgb b) {
    const double la = luminance(a), lb = luminance(b);
    const double hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
}

// Transparency slider: never below the theme floor (legibility over a
// bright/busy desktop), never above fully opaque.
inline int clampOpacityPercent(const Theme& t, int requested) {
    if (requested < t.minOpacityPercent) return t.minOpacityPercent;
    return requested > 100 ? 100 : requested;
}

// Reduced motion / high contrast: all decorative animation off, durations 0.
// High contrast additionally means the caller must use system colours.
inline bool animationEnabled(const Theme& t, bool reducedMotion, bool highContrast) {
    return t.decorativeAnimation && !reducedMotion && !highContrast;
}
inline int effectiveMotionMs(int ms, bool reducedMotion, bool highContrast) {
    return (reducedMotion || highContrast) ? 0 : ms;
}

// --- STT engine mapping (Garu correction; Doty direction 2026-12-31) ---
// Runtime is local Sherpa-ONNX. Parakeet V3 covers PT/EN/ES/FR/DE;
// Cohere Transcribe 2 Nano covers JA/ZH. Whisper is legacy fallback only.
// Invalid combinations (e.g. Cohere + PT-PT) are refused, never silently
// remapped.
enum class SttEngine { parakeetV3, cohereTranscribe2Nano, whisperLegacyFallback };
inline const char* sttRuntimeName() { return "Sherpa-ONNX (local)"; }
inline const char* sttEngineName(SttEngine e) {
    switch (e) {
        case SttEngine::parakeetV3: return "Parakeet V3";
        case SttEngine::cohereTranscribe2Nano: return "Cohere Transcribe 2 Nano";
        case SttEngine::whisperLegacyFallback: return "Whisper (fallback legado)";
    }
    return "";
}
inline bool sttEngineSupportsLanguage(SttEngine e, std::string_view lang) {
    const std::string_view base = lang.substr(0, 2);
    if (e == SttEngine::parakeetV3)
        return base=="pt"||base=="en"||base=="es"||base=="fr"||base=="de";
    if (e == SttEngine::cohereTranscribe2Nano)
        return base=="ja"||base=="zh";
    return true;  // legacy fallback: allowed, but labelled as such
}
inline SttEngine recommendedSttEngine(std::string_view lang) {
    const std::string_view base = lang.substr(0, 2);
    if (base=="ja"||base=="zh") return SttEngine::cohereTranscribe2Nano;
    return SttEngine::parakeetV3;
}

}  // namespace lumiere_themes
