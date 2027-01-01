#pragma once
// The tray is the default. Check before RegisterHotKey (and before unregistering
// a working chord): WM_HOTKEY arrives after Windows has consumed the keystroke.
// These are persisted Win32 wire values, independent of interface language.
namespace lumiere_invocation_hotkey {
inline constexpr unsigned controlShift = 0x0006;
inline constexpr unsigned space = 0x20;
constexpr bool canRegister(unsigned mods, unsigned vk) {
    return mods == controlShift && vk == space;
}
constexpr bool supported(unsigned mods, unsigned vk) {
    return (mods == 0 && vk == 0) || canRegister(mods, vk);
}
// Keep the stored preference unchanged until a new explicit choice succeeds.
// Ctrl+Alt can be AltGr; Ctrl+Shift+Space is nonbreaking space in Word.
constexpr bool retired(unsigned mods, unsigned vk) {
    return (mods == 3 && (vk == 32 || vk == 76)) || (mods == 6 && vk == 122);
}
} // namespace lumiere_invocation_hotkey
