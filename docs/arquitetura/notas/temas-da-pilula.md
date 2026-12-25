# Pill themes

The pill and shortcut panel have three themes: Liquid Glass (default), Dark, and Light. The choice lives in `UserDefaults` (`Lumiere.pillTheme`; see `PillThemeSettings`). Views observe the key, so changes take effect immediately.

- On macOS 26+, Liquid Glass uses `glassEffect`; earlier releases use regular material.
- We avoid `.glassEffectID` when animating width: on macOS 27.3 the container's shape cache left a rectangular trail on collapse.
- Reduce Transparency replaces Liquid Glass and Light with solid surfaces; Increase Contrast strengthens borders.
- `DobraThemeTests` requires contrast of at least 4.5:1 for text and buttons and 3:1 for icons in all three themes, in light and dark appearances. Error-state pixel measurements on macOS 27.3 ranged from 8.7:1 to 17.3:1.
