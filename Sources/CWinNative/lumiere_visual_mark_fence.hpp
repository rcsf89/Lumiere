#pragma once
#include <cstdint>

namespace lumiere_visual_mark {
using Tick=std::uint64_t;
struct Scope {
    Tick admission=0,generation=0,step=0;
    constexpr bool valid() const noexcept {return admission && generation && step;}
    constexpr bool unbound() const noexcept {return !admission && !generation && !step;}
    constexpr bool same(Scope b) const noexcept {
        return admission==b.admission && generation==b.generation && step==b.step;
    }
};
// UI-thread confined. The external fence epoch is atomically revoked at
// admission/confirmation boundaries before queued native work can run.
struct Fence {
    Scope last{},active{};
    Tick activeEpoch=0;
    constexpr bool begin(Scope requested,Tick admission,Tick generation,Tick stamp,Tick epoch,bool available) noexcept {
        if (!available || !requested.valid() || requested.admission!=admission || requested.generation!=generation ||
            !stamp || stamp!=epoch || epoch==UINT64_MAX) return false;
        if (last.admission==admission && last.generation==generation && requested.step<=last.step) return false;
        last=active=requested;activeEpoch=epoch;return true;
    }
    constexpr bool allows(Scope requested,Tick admission,Tick generation,Tick epoch,bool available) const noexcept {
        return available && requested.valid() && active.same(requested) && requested.admission==admission &&
            requested.generation==generation && activeEpoch==epoch && epoch!=UINT64_MAX;
    }
    constexpr bool end(Scope requested,Tick admission,Tick generation,Tick epoch,bool available) noexcept {
        if (!allows(requested,admission,generation,epoch,available)) return false;
        retire(); return true;
    }
    constexpr void retire() noexcept {active={};activeEpoch=0;} // high-water retained for this turn
};
}
