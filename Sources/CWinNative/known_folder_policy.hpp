#ifndef LUMIERE_KNOWN_FOLDER_POLICY_HPP
#define LUMIERE_KNOWN_FOLDER_POLICY_HPP

#include <cstdint>

namespace known_folder {
enum Location : int { unavailable = 0, different = 1, requested = 2 };

// No title or basename, prefix, or case-folded path alone establishes identity.
// A path/namespace disagreement is ambiguous, not evidence for a new open.
inline Location compare(bool complete, bool samePidl, bool exactPath, bool sameOrdinalIgnoringCase) {
    if (!complete) return unavailable;
    if (samePidl && exactPath && sameOrdinalIgnoringCase) return requested;
    if (!samePidl && !exactPath && !sameOrdinalIgnoringCase) return different;
    return unavailable;
}

// Re-resolving the known folder can block or allow Explorer to navigate
// under the same HWND. Therefore the last location proof must come AFTER it,
// and the initial and final complete observations must agree. No action
// dispatch or unrelated potentially slow lookup belongs after finalRead.
template <class InitialRead, class RecheckRegistration, class FinalRead>
Location stableObservation(InitialRead initialRead, RecheckRegistration recheckRegistration,
                           FinalRead finalRead) {
    const Location initial = initialRead();
    if (initial == unavailable || !recheckRegistration()) return unavailable;
    const Location final = finalRead();
    return final == initial ? final : unavailable;
}

// ShellWindows can represent several tabs/children under one frame. Inspect
// the location only if the exact top-level window occurs once and no child
// registration shares its root. Other windows contribute handles only.
struct Match {
    std::uintptr_t wanted;
    int exact = 0;
    bool ambiguous = false;
    bool add(std::uintptr_t handle, std::uintptr_t root) {
        if (!handle || !root) ambiguous = true;
        if (handle == wanted) {
            if (root != wanted || ++exact != 1) ambiguous = true;
        } else if (root == wanted) {
            ambiguous = true;
        }
        return !ambiguous;
    }
    bool unique() const { return !ambiguous && exact == 1; }
};
}
#endif
