// Syntax-only executable specification: no Windows headers, HWNDs, input,
// file writes or account/profile required. Compile with -std=c++17 -fsyntax-only.
#include "../../../Sources/CWinNative/lumiere_invocation_hotkey_policy.h"
#include "../../../Sources/CWinNative/lumiere_interface_language_state.h"
namespace {
namespace key = lumiere_invocation_hotkey;
using Locale = lumiere_interface_language::State;
constexpr bool hotkeyMatrix() {
    // Includes AltGr+L/Space, plain edit keys, Esc/Stop, F12 (debugger),
    // IME/Windows keys and combinations of AltGr with Shift or other flags.
    for (unsigned m=0;m<16;++m)
        for (unsigned k=0;k<256;++k) {
            const bool functional=(m==6 && k==32), off=(!m && !k);
            const bool old=(m==3 && (k==32 || k==76)) || (m==6 && k==122);
            if (key::canRegister(m,k)!=functional ||
                key::supported(m,k)!=(functional || off) ||
                key::retired(m,k)!=old) return false;
        }
    return !key::supported(0x4006,32) && !key::supported(6,0x17a);
}
static_assert(hotkeyMatrix());
constexpr bool reopenedSettings() {
    for (int language=0; language<7; ++language) {
        Locale s; unsigned long long old=0,newer=0;
        if (!s.accept(0,0,0,false) ||
            s.mint((language+1)%7,8,old)==Locale::Mint::invalid) return false;
        // A no-op is expected if the requested language was the bootstrap.
        if (!old && s.mint(1,8,old)!=Locale::Mint::issued) return false;
        s.invalidatePending(); // closing invalidates HWND ownership, not a durable save
        if (s.accept(language,old,9,true)) return false;
        if (s.mint(2,9,newer)!=Locale::Mint::issued ||
            s.settleDetached(language,old) || s.accept(language,old,9,true) ||
            !s.accept(language,newer,9,true) || s.confirmed!=language) return false;
        // Recreate without newer request: the final authoritative ACK may update
        // global locale once, never a request bound to the old presentation.
        if (s.mint((language+1)%7,10,newer)!=Locale::Mint::issued) return false;
        s.invalidatePending();
        if (s.accept(language,newer,11,true) || !s.settleDetached(language,newer) ||
            s.settleDetached(language,newer) || s.pendingActive || s.confirmed!=language)
            return false;
    }
    return true;
}
static_assert(reopenedSettings());
}
