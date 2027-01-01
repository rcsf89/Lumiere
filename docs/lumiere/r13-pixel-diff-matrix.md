# Pixel differences and edge-case test matrix (R12-B)

## Implementation

- `Sources/CWinNative/lumiere_pixel_diff.hpp` is a pure, header-only helper. The grid is configurable: the default is 8 columns × 6 rows on a 96 × 54 frame (12 × 9 pixels per tile). To get 8 × 6-pixel tiles instead, use 12 columns and 9 rows.
- `Tests/Fixtures/r13_pixel_diff_fixture.cpp` contains 513 assertions.
- `scripts/check-r11-portable.py` adds the fixture to the portable runner’s allowlist.

## Comparison rules

A pixel changes when any compared channel differs by **more than** `channelThreshold`. Equality does not count. Alpha is ignored unless `includeAlpha` is enabled because capture buffers may use it as padding.

A tile changes when at least one pixel changes and its fraction reaches `minChangedPermille`. The exact fractional threshold counts; zero means one changed pixel is enough. A stride greater than `width*4` is permitted; row padding is not read. Zero stride means tightly packed pixels.

Malformed input returns `valid=false` and no tiles. This includes null buffers, nonpositive dimensions, insufficient stride or buffer length, grids outside 1–64, permille outside 0–1000, or unreasonable dimensions. Size arithmetic is checked against a 1 GiB limit and must not wrap on 32-bit systems. Different frame dimensions set `dimensionsChanged=true` and mark all tiles; a resize must never look like “no change”.

A changed tile is only a hint to observe the current window again through the normal protected path. It is not proof of an action or permission to act.

## What the fixture covers

Identical frames; one pixel at all four corners and at tile boundaries; changes crossing boundaries; a wholly changed frame; strict threshold equality, +1 and 255; default and opt-in alpha handling; minimum fractions (26 versus 27 of 108 pixels at 250 permille, and 1000 permille); a nondivisible 95 × 53 frame with one-pixel-shorter edge tiles; a 12 × 9 grid; stride padding containing unrelated bytes; resizing in both directions; 13 malformed inputs; and deterministic output.

## Integration checks still open at the time of this note

### Pixel differences

- [ ] Confirm that 8 × 6 denotes grid dimensions rather than tile pixels. Integration tests depend on the distinction.
- [ ] Establish the source and downsampling filter of the 96 × 54 frame. Nearest-neighbor can miss a one-pixel change; averaging can dilute it below threshold. Test a cursor, caret and digit through the actual capture and downsampling path.
- [ ] Calibrate the channel and changed-fraction thresholds on real stationary and slightly changed frames. Compression, antialiasing and subpixel text can produce small changes in many tiles. The 0/0 defaults give maximum sensitivity, not a calibrated balance.
- [ ] Check premultiplied versus straight alpha when alpha comparison is enabled. Document whether the caller supplies BGRA or RGBA; per-channel delta is independent of the order as long as it is consistent.
- [ ] Test tile-to-screen coordinates at 100%, 150% and 200% DPI, including a monitor to the left of the primary display.
- [ ] Mask protected regions **before** computing the difference so a changed secure field cannot be inferred from tile metadata.
- [ ] Measure larger grids before optimizing. Per-tile early exit would lose the exact changed-pixel count and maximum delta.

### Windows short element IDs (`e1`, `e2`, …)

- [ ] Bind each short ID to the snapshot and generation that issued it. Never resolve a stale ID against a later snapshot that happens to reuse the same number.
- [ ] Reject empty or duplicate runtime IDs rather than aliasing separate elements.
- [ ] Map parent, selected and focused elements through the same dictionary. Filtering a parent must not reparent or silently renumber it.
- [ ] Keep the complete runtime ID for exact identity, receipts and scoped guides; the short ID is a presentation aid.
- [ ] Keep numbering stable for an unchanged tree. Insertion near the start can renumber later elements, so consumers must not carry a short ID across generations.
- [ ] Check IDs beyond `e1000` and collisions with real automation identifiers beginning with `e`.
- [ ] Where a diagnostic needs unambiguous identity, a bare short ID is insufficient; retain its generation or the appropriate runtime ID, subject to the normal privacy rules.

## Historical local results

On Linux x86_64, `r13_pixel_diff_fixture` passed 513 assertions and `r13_motion_fixture` passed 443 assertions. Both used g++ in C++17 mode with `-Wall -Wextra -Werror -O2` and ASan/UBSan and exited with code 0. The portable runner passed 11/11 fixtures. No Swift test result was available for that run.
