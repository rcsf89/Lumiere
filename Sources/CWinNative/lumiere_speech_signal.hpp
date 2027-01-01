#pragma once
#include <cstddef>

// A floor on the whole utterance, never a filter that removes individual
// quiet words. Require one 20 ms frame at or above -54 dBFS before decoding.
// This only rejects near-silence. Endpointing and token checks still apply.
inline bool lumiere_has_signal(const float* pcm, std::size_t count) noexcept {
    constexpr std::size_t frame = 320;
    for (std::size_t offset=0; offset+frame<=count; offset+=frame) {
        double energy=0;
        for (std::size_t j=0; j<frame; ++j) {
            double sample=pcm[offset+j];
            energy+=sample*sample;
        }
        if (energy>=frame*0.002*0.002) return true;
    }
    return false;
}
