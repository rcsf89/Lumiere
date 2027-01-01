#pragma once

#include <cstddef>
#include <cstdint>

namespace lumiere_wic {

constexpr std::uint64_t maxInputPixels = 256ULL * 1024 * 1024 / 4;
constexpr std::uint64_t maxEncodedBytes = 512ULL * 1024 * 1024;

// Match WindowsPixelFootprint's 256 MiB budget. Check before computing a
// UINT stride, indexing by x*4, allocating or giving the buffer size to WIC.
inline bool inputFits(int width, int height) noexcept {
    return width > 0 && height > 0 &&
           static_cast<std::uint64_t>(width) * static_cast<std::uint64_t>(height) <= maxInputPixels;
}

// Stat gives the encoded length; GlobalSize is only an upper bound and may
// include allocator padding. Refuse unrepresentable or inconsistent lengths.
inline std::size_t exactLength(std::uint64_t logical, std::size_t capacity) noexcept {
    if (logical == 0 || logical > maxEncodedBytes || logical > capacity) return 0;
    return static_cast<std::size_t>(logical);
}

} // namespace lumiere_wic
