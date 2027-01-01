#include "../../Sources/CWinNative/lumiere_pixel_diff.hpp"

#include <cstdint>
#include <iostream>
#include <vector>

namespace {

using namespace lumiere_pixel_diff;

int assertions = 0;
#define TEST(x)                                                        \
    do {                                                               \
        if (!(x)) {                                                    \
            std::cerr << "FAIL " << __LINE__ << ": " #x "\n";          \
            return 1;                                                  \
        }                                                              \
        ++assertions;                                                  \
    } while (0)

// Synthetic RGBA frame, every pixel opaque black unless painted.
struct Frame {
    int width;
    int height;
    std::size_t stride;
    std::vector<std::uint8_t> bytes;

    Frame(int w, int h, std::size_t padBytes = 0)
        : width(w),
          height(h),
          stride(static_cast<std::size_t>(w) * 4 + padBytes),
          bytes(stride * static_cast<std::size_t>(h), 0) {
        for (int y = 0; y < h; ++y)
            for (int x = 0; x < w; ++x) set(x, y, 0, 0, 0, 255);
    }

    void set(int x, int y, int r, int g, int b, int a = 255) {
        std::uint8_t* p = bytes.data() + static_cast<std::size_t>(y) * stride +
                          static_cast<std::size_t>(x) * 4;
        p[0] = static_cast<std::uint8_t>(r);
        p[1] = static_cast<std::uint8_t>(g);
        p[2] = static_cast<std::uint8_t>(b);
        p[3] = static_cast<std::uint8_t>(a);
    }

    FrameView view() const {
        return FrameView{bytes.data(), bytes.size(), width, height, stride};
    }
};

const Tile& tileAt(const Result& r, int col, int row, int columns = 8) {
    return r.tiles[static_cast<std::size_t>(row * columns + col)];
}

}  // namespace

int main() {
    // Default grid on the agreed frame: 8x6 tiles of 12x9 over 96x54.
    {
        Frame a(96, 54), b(96, 54);
        const Result r = compare(a.view(), b.view());
        TEST(r.valid && !r.dimensionsChanged && !r.anyChange());
        TEST(r.tiles.size() == 48);
        TEST(r.changedTiles == 0 && r.changedPixels == 0);
        for (const Tile& t : r.tiles) {
            TEST(t.width == 12 && t.height == 9);
            TEST(t.totalPixels == 108 && t.changedPixels == 0);
            TEST(!t.changed && t.maxChannelDelta == 0);
        }
        // Tiles partition the frame exactly, in row-major order.
        TEST(tileAt(r, 0, 0).x == 0 && tileAt(r, 0, 0).y == 0);
        TEST(tileAt(r, 7, 5).x == 84 && tileAt(r, 7, 5).y == 45);
    }

    // One changed pixel marks exactly its own tile, corners included.
    for (const auto& spot : {std::pair{0, 0}, {95, 0}, {0, 53}, {95, 53},
                             {12, 9}, {47, 26}}) {
        Frame a(96, 54), b(96, 54);
        b.set(spot.first, spot.second, 255, 255, 255);
        const Result r = compare(a.view(), b.view());
        TEST(r.valid && r.anyChange());
        TEST(r.changedTiles == 1 && r.changedPixels == 1);
        const int col = spot.first / 12, row = spot.second / 9;
        TEST(tileAt(r, col, row).changed);
        TEST(tileAt(r, col, row).changedPixels == 1);
        TEST(tileAt(r, col, row).maxChannelDelta == 255);
    }

    // A change straddling a tile border marks both neighbours, and a
    // full-frame change marks every tile with every pixel counted.
    {
        Frame a(96, 54), b(96, 54);
        b.set(11, 4, 10, 0, 0);
        b.set(12, 4, 10, 0, 0);
        const Result r = compare(a.view(), b.view());
        TEST(r.changedTiles == 2 && r.changedPixels == 2);
        TEST(tileAt(r, 0, 0).changed && tileAt(r, 1, 0).changed);

        Frame c(96, 54);
        for (int y = 0; y < 54; ++y)
            for (int x = 0; x < 96; ++x) c.set(x, y, 1, 2, 3);
        const Result full = compare(a.view(), c.view());
        TEST(full.changedTiles == 48);
        TEST(full.changedPixels == 96u * 54u);
    }

    // Channel threshold is strict: delta == threshold is not a change,
    // threshold + 1 is, in any single compared channel.
    {
        Frame a(96, 54), b(96, 54);
        Config cfg;
        cfg.channelThreshold = 16;
        b.set(0, 0, 16, 0, 0);
        TEST(!compare(a.view(), b.view(), cfg).anyChange());
        b.set(0, 0, 0, 17, 0);
        const Result r = compare(a.view(), b.view(), cfg);
        TEST(r.changedTiles == 1 && tileAt(r, 0, 0).maxChannelDelta == 17);
        // Threshold 255 suppresses even a black-to-white flip.
        cfg.channelThreshold = 255;
        b.set(0, 0, 255, 255, 255);
        TEST(!compare(a.view(), b.view(), cfg).anyChange());
    }

    // Alpha is padding by default and content only on request.
    {
        Frame a(96, 54), b(96, 54);
        b.set(30, 20, 0, 0, 0, 0);
        TEST(!compare(a.view(), b.view()).anyChange());
        Config cfg;
        cfg.includeAlpha = true;
        const Result r = compare(a.view(), b.view(), cfg);
        TEST(r.changedTiles == 1 && tileAt(r, 2, 2).changed);
    }

    // Minimum changed fraction: exact boundary counts, one pixel
    // below it does not. Tile has 108 pixels; 250 permille needs 27.
    {
        Frame a(96, 54), b(96, 54);
        Config cfg;
        cfg.minChangedPermille = 250;
        for (int i = 0; i < 26; ++i) b.set(i % 12, i / 12, 9, 9, 9);
        Result r = compare(a.view(), b.view(), cfg);
        TEST(tileAt(r, 0, 0).changedPixels == 26);
        TEST(!tileAt(r, 0, 0).changed && !r.anyChange());
        b.set(2, 2, 9, 9, 9);  // 27th pixel, still inside tile (0,0)
        r = compare(a.view(), b.view(), cfg);
        TEST(tileAt(r, 0, 0).changedPixels == 27);
        TEST(tileAt(r, 0, 0).changed && r.changedTiles == 1);
        // 1000 permille demands the whole tile.
        cfg.minChangedPermille = 1000;
        TEST(!compare(a.view(), b.view(), cfg).anyChange());
    }

    // Non-divisible frame: edge tiles shrink by at most one pixel and
    // every pixel is covered exactly once.
    {
        Frame a(95, 53), b(95, 53);
        b.set(94, 52, 255, 0, 0);
        const Result r = compare(a.view(), b.view());
        TEST(r.valid && r.tiles.size() == 48);
        std::uint64_t covered = 0;
        for (const Tile& t : r.tiles) {
            covered += t.totalPixels;
            TEST(t.width == 11 || t.width == 12);
            TEST(t.height == 8 || t.height == 9);
            TEST(t.x + t.width <= 95 && t.y + t.height <= 53);
        }
        TEST(covered == 95u * 53u);
        TEST(r.changedTiles == 1 && tileAt(r, 7, 5).changed);
    }

    // The other reading of "8x6": 8x6-pixel tiles are a 12x9 grid,
    // same function, different parameters.
    {
        Frame a(96, 54), b(96, 54);
        b.set(95, 53, 0, 0, 255);
        Config cfg;
        cfg.tileColumns = 12;
        cfg.tileRows = 9;
        const Result r = compare(a.view(), b.view(), cfg);
        TEST(r.tiles.size() == 108 && r.changedTiles == 1);
        TEST(tileAt(r, 11, 8, 12).changed);
        TEST(tileAt(r, 11, 8, 12).width == 8);
        TEST(tileAt(r, 11, 8, 12).height == 6);
    }

    // Stride padding is never read: garbage in the pad bytes of one
    // frame is not a change, and a real change still localizes.
    {
        Frame a(96, 54, 64), b(96, 54, 64);
        for (int y = 0; y < 54; ++y)
            for (std::size_t i = 96 * 4; i < a.stride; ++i)
                b.bytes[static_cast<std::size_t>(y) * b.stride + i] = 0xAB;
        TEST(!compare(a.view(), b.view()).anyChange());
        b.set(95, 53, 255, 255, 255);
        const Result r = compare(a.view(), b.view());
        TEST(r.changedTiles == 1 && tileAt(r, 7, 5).changed);
        // Tightly packed views (stride 0) read the same pixels.
        FrameView packedA = a.view(), packedB = b.view();
        packedA.strideBytes = 0;
        packedA.byteCount = 96u * 54u * 4u;
        packedB = packedA;
        packedB.data = b.bytes.data();
        // Packed reading of a padded buffer misaligns rows by design;
        // it must still be memory-safe and simply report a change.
        TEST(compare(packedA, packedB).valid);
    }

    // A resize is a change with every tile marked, never "no change",
    // in either direction and even when pixels would match.
    for (const auto& dims : {std::pair{96, 54}, {48, 54}, {96, 27}}) {
        Frame a(96, 54), b(dims.first, dims.second);
        if (dims.first == 96 && dims.second == 54) continue;
        const Result r = compare(a.view(), b.view());
        TEST(r.valid && r.dimensionsChanged && r.anyChange());
        TEST(r.changedTiles == 48);
        const Result back = compare(b.view(), a.view());
        TEST(back.valid && back.dimensionsChanged && back.anyChange());
    }

    // Malformed input is refused whole: no tiles, no partial answer.
    {
        Frame a(96, 54), b(96, 54);
        FrameView bad = b.view();
        bad.data = nullptr;
        TEST(!compare(a.view(), bad).valid);
        bad = b.view();
        bad.width = 0;
        TEST(!compare(a.view(), bad).valid);
        bad = b.view();
        bad.height = -3;
        TEST(!compare(a.view(), bad).valid);
        bad = b.view();
        bad.strideBytes = 96 * 4 - 1;  // stride narrower than a row
        TEST(!compare(a.view(), bad).valid);
        bad = b.view();
        bad.byteCount -= 1;  // one byte short of the declared shape
        TEST(!compare(a.view(), bad).valid);
        // Absurd declared shape over a small buffer: refused by the
        // checked extent, without overflow or out-of-bounds reads.
        bad = b.view();
        bad.width = 100000;
        bad.height = 100000;
        bad.strideBytes = 400000;
        TEST(!compare(a.view(), bad).valid);
        bad.width = 2000000000;
        bad.height = 2000000000;
        bad.strideBytes = 0;
        TEST(!compare(a.view(), bad).valid);

        Config cfg;
        cfg.tileColumns = 0;
        TEST(!compare(a.view(), b.view(), cfg).valid);
        cfg.tileColumns = 65;
        TEST(!compare(a.view(), b.view(), cfg).valid);
        cfg.tileColumns = 8;
        cfg.tileRows = -1;
        TEST(!compare(a.view(), b.view(), cfg).valid);
        cfg.tileRows = 6;
        cfg.minChangedPermille = 1001;
        TEST(!compare(a.view(), b.view(), cfg).valid);
        cfg.minChangedPermille = -1;
        TEST(!compare(a.view(), b.view(), cfg).valid);
        // Refusals carry no tiles a caller could mistake for a result.
        TEST(compare(a.view(), bad).tiles.empty());
        TEST(!compare(a.view(), bad).anyChange());
    }

    // Resize grid belongs to the after frame: a transposed resize
    // reports coordinates inside 10x100, not an inflated 100x100.
    {
        Frame a(100, 10), b(10, 100);
        const Result r = compare(a.view(), b.view());
        TEST(r.valid && r.dimensionsChanged && r.changedTiles == 48);
        TEST(r.changedPixels == 10u * 100u);
        for (const Tile& t : r.tiles) {
            TEST(t.changed && t.totalPixels > 0);
            TEST(t.x + t.width <= 10 && t.y + t.height <= 100);
        }
    }

    // A grid finer than the frame clamps to one tile per pixel
    // row/column: no empty tiles, in identity or resize.
    {
        Frame a(4, 3), b(4, 3);
        Result r = compare(a.view(), b.view());
        TEST(r.valid && r.tiles.size() == 12 && !r.anyChange());
        for (const Tile& t : r.tiles) TEST(t.totalPixels == 1);
        b.set(3, 2, 255, 255, 255);
        r = compare(a.view(), b.view());
        TEST(r.changedTiles == 1 && r.changedPixels == 1);
        Frame c(2, 2);
        r = compare(a.view(), c.view());
        TEST(r.dimensionsChanged && r.tiles.size() == 4);
        TEST(r.changedTiles == 4 && r.changedPixels == 4);
    }

    // Determinism: identical inputs give identical tile reports.
    {
        Frame a(96, 54), b(96, 54);
        b.set(13, 10, 40, 0, 0);
        b.set(90, 50, 0, 0, 41);
        const Result r1 = compare(a.view(), b.view());
        const Result r2 = compare(a.view(), b.view());
        TEST(r1.changedTiles == r2.changedTiles);
        TEST(r1.tiles.size() == r2.tiles.size());
        for (std::size_t i = 0; i < r1.tiles.size(); ++i) {
            TEST(r1.tiles[i].changed == r2.tiles[i].changed);
            TEST(r1.tiles[i].changedPixels == r2.tiles[i].changedPixels);
            TEST(r1.tiles[i].maxChannelDelta ==
                 r2.tiles[i].maxChannelDelta);
        }
    }

    std::cout << "r13_pixel_diff_fixture: " << assertions
              << " assertions passed\n";
    return 0;
}
