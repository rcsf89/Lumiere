// lumiere_pixel_diff.hpp - Pure tile pixel-diff for visual change hints.
//
// Compares two RGBA8 frames tile by tile and reports which tiles
// changed, so a caller can wake a verifier for the changed region
// instead of re-examining the whole frame. Like the other
// lumiere_*.hpp helpers this is platform-independent and header-only;
// no Win32 types cross this boundary.
//
// A changed tile is a hint, never evidence that an action worked:
// callers must re-observe through their ordinary protected path
// before drawing any conclusion, exactly as with the existing
// visual-change digest.
//
// Contract:
// - Frames are tightly described by width/height/strideBytes; the
//   stride may exceed width*4 and padding bytes are never read.
// - A pixel counts as changed when any compared channel differs by
//   more than Config::channelThreshold. Alpha is compared only when
//   Config::includeAlpha is set, because capture alpha is often
//   padding rather than content.
// - A tile counts as changed when at least one pixel changed and the
//   changed fraction reaches Config::minChangedPermille (0 = any
//   single changed pixel marks the tile).
// - Malformed input (null data, non-positive dimensions, stride
//   smaller than a row, buffers too short for the declared shape,
//   tile grid outside 1..64 per axis, permille outside 0..1000)
//   returns valid=false and no tiles. Nothing is read out of bounds
//   and no size arithmetic wraps: every extent is checked before use.
// - Frames of different dimensions are a change, not an error:
//   valid=true, dimensionsChanged=true, and the grid is laid over
//   the new (after) frame with every tile marked changed, so tile
//   coordinates always belong to the frame the caller now holds.
//   A resize must never read as "no change".
// - A grid finer than the frame is clamped to the frame extent
//   (at most one tile per pixel row/column), so no empty tiles are
//   ever reported.

#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace lumiere_pixel_diff {

struct FrameView {
    const std::uint8_t* data = nullptr;
    std::size_t byteCount = 0;
    int width = 0;
    int height = 0;
    std::size_t strideBytes = 0;  // 0 means tightly packed width*4
};

struct Config {
    int tileColumns = 8;
    int tileRows = 6;
    std::uint8_t channelThreshold = 0;
    int minChangedPermille = 0;
    bool includeAlpha = false;
};

struct Tile {
    int column = 0;
    int row = 0;
    int x = 0;
    int y = 0;
    int width = 0;
    int height = 0;
    std::uint32_t changedPixels = 0;
    std::uint32_t totalPixels = 0;
    std::uint8_t maxChannelDelta = 0;
    bool changed = false;
};

struct Result {
    bool valid = false;
    bool dimensionsChanged = false;
    std::vector<Tile> tiles;
    std::uint32_t changedTiles = 0;
    std::uint64_t changedPixels = 0;

    bool anyChange() const noexcept {
        return valid && (dimensionsChanged || changedTiles > 0);
    }
};

namespace detail {

// Smallest byte count a frame with this shape must provide, or 0
// when the shape itself is malformed. Checked arithmetic throughout:
// width/height are ints, so width*4 and stride*(height-1) are
// computed in 64 bits and rejected past a generous capture ceiling
// instead of wrapping size_t on 32-bit builds.
inline std::size_t requiredBytes(const FrameView& frame,
                                 std::size_t& strideOut) noexcept {
    if (frame.data == nullptr || frame.width <= 0 || frame.height <= 0) {
        return 0;
    }
    const std::uint64_t rowBytes =
        static_cast<std::uint64_t>(frame.width) * 4u;
    const std::uint64_t stride =
        frame.strideBytes == 0 ? rowBytes : frame.strideBytes;
    if (stride < rowBytes) return 0;
    // 1 GiB ceiling: far above any real capture this hint serves,
    // far below overflow for the multiplication below.
    constexpr std::uint64_t kMaxFrameBytes = 1ull << 30;
    if (stride > kMaxFrameBytes) return 0;
    const std::uint64_t total =
        stride * static_cast<std::uint64_t>(frame.height - 1) + rowBytes;
    if (total > kMaxFrameBytes) return 0;
    strideOut = static_cast<std::size_t>(stride);
    return static_cast<std::size_t>(total);
}

// Tile span [begin, end) for index i of n tiles over extent pixels.
// Partitioning by proportional boundaries keeps edge tiles within
// one pixel of the interior size when extent is not divisible, and
// covers every pixel exactly once.
inline void span(int extent, int tiles, int index, int& begin,
                 int& end) noexcept {
    begin = static_cast<int>(static_cast<std::int64_t>(extent) * index /
                             tiles);
    end = static_cast<int>(static_cast<std::int64_t>(extent) *
                           (index + 1) / tiles);
}

}  // namespace detail

inline Result compare(const FrameView& before, const FrameView& after,
                      const Config& config = Config{}) {
    Result result;
    if (config.tileColumns < 1 || config.tileColumns > 64 ||
        config.tileRows < 1 || config.tileRows > 64 ||
        config.minChangedPermille < 0 ||
        config.minChangedPermille > 1000) {
        return result;
    }
    std::size_t beforeStride = 0, afterStride = 0;
    const std::size_t beforeNeed =
        detail::requiredBytes(before, beforeStride);
    const std::size_t afterNeed = detail::requiredBytes(after, afterStride);
    if (beforeNeed == 0 || afterNeed == 0 ||
        before.byteCount < beforeNeed || after.byteCount < afterNeed) {
        return result;
    }

    result.valid = true;
    result.dimensionsChanged =
        before.width != after.width || before.height != after.height;
    // Coordinates belong to the after frame, resize or not.
    const int width = after.width;
    const int height = after.height;
    const int tileColumns = (std::min)(config.tileColumns, width);
    const int tileRows = (std::min)(config.tileRows, height);
    result.tiles.reserve(static_cast<std::size_t>(tileColumns) *
                         static_cast<std::size_t>(tileRows));

    for (int row = 0; row < tileRows; ++row) {
        int y0 = 0, y1 = 0;
        detail::span(height, tileRows, row, y0, y1);
        for (int col = 0; col < tileColumns; ++col) {
            int x0 = 0, x1 = 0;
            detail::span(width, tileColumns, col, x0, x1);
            Tile tile;
            tile.column = col;
            tile.row = row;
            tile.x = x0;
            tile.y = y0;
            tile.width = x1 - x0;
            tile.height = y1 - y0;
            tile.totalPixels = static_cast<std::uint32_t>(tile.width) *
                               static_cast<std::uint32_t>(tile.height);

            if (result.dimensionsChanged) {
                tile.changedPixels = tile.totalPixels;
                tile.maxChannelDelta = 255;
                tile.changed = tile.totalPixels > 0;
            } else {
                const int channels = config.includeAlpha ? 4 : 3;
                for (int y = y0; y < y1; ++y) {
                    const std::uint8_t* a =
                        before.data +
                        static_cast<std::size_t>(y) * beforeStride +
                        static_cast<std::size_t>(x0) * 4;
                    const std::uint8_t* b =
                        after.data +
                        static_cast<std::size_t>(y) * afterStride +
                        static_cast<std::size_t>(x0) * 4;
                    for (int x = x0; x < x1; ++x, a += 4, b += 4) {
                        std::uint8_t worst = 0;
                        for (int c = 0; c < channels; ++c) {
                            const int delta = a[c] > b[c]
                                                  ? a[c] - b[c]
                                                  : b[c] - a[c];
                            if (delta > worst) {
                                worst = static_cast<std::uint8_t>(delta);
                            }
                        }
                        if (worst > tile.maxChannelDelta) {
                            tile.maxChannelDelta = worst;
                        }
                        if (worst > config.channelThreshold) {
                            ++tile.changedPixels;
                        }
                    }
                }
                tile.changed =
                    tile.changedPixels > 0 &&
                    static_cast<std::uint64_t>(tile.changedPixels) * 1000 >=
                        static_cast<std::uint64_t>(
                            config.minChangedPermille) *
                            tile.totalPixels;
            }

            if (tile.changed) ++result.changedTiles;
            result.changedPixels += tile.changedPixels;
            result.tiles.push_back(tile);
        }
    }
    return result;
}

}  // namespace lumiere_pixel_diff
