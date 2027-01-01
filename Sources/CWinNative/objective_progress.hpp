#pragma once
#include "lumiere_interface_catalog.h"
#include <cstdint>
#include <string>

// The native UI alone mints an admission BEFORE the text callback. One turn
// may consume it, once, and only its matching terminal event may complete it.
struct LumiereObjectiveProgress {
    std::uint64_t issued = 0, admission = 0;
    std::string turn;
    bool scrolling = false, applied = false, blocked = false, incomplete = false, sealed = false, completed = false;

    void invalidate() {
        admission = 0; turn.clear(); scrolling = applied = blocked = incomplete = sealed = completed = false;
    }

    // Shares the monotonic namespace, but does not open an effect/progress admission.
    // Generic accessible voice activation may display its own answer only.
    std::uint64_t reserveReplyOnly() {
        invalidate();
        return issued == UINT64_MAX ? 0 : ++issued;
    }
    std::uint64_t admitText() {
        admission = reserveReplyOnly(); // exhaustion fails closed
        return admission;
    }

    bool accept(int event, std::uint64_t ticket, const std::string& id) {
        if (!ticket || ticket != admission || id.size() != 36) return false;
        if (event == 1) {
            if (!turn.empty()) return false;
            turn = id; return true;
        }
        if (id != turn) return false;
        if (event == 4) { invalidate(); return true; }
        if (sealed) return false;
        if (event == 8 && !scrolling) { scrolling = true; return true; }
        if (event == 2 && !applied) { applied = true; return true; }
        if (event == 3 && !blocked) { blocked = incomplete = true; return true; }
        if (event == 7 && !incomplete) { incomplete = true; return true; }
        if (event == 5) { sealed = true; return true; }
        if (event == 6 && applied && !blocked && !incomplete) {
            sealed = completed = true; return true;
        }
        return false;
    }

    bool permitsCompletion() const {
        return admission && !turn.empty() && sealed && completed && applied && !blocked && !incomplete;
    }

    const wchar_t* caption(int pillState) const {
        if (turn.empty()) return nullptr;
        if (pillState == 8 && permitsCompletion()) return lumiere_interface::text("0be593cb641650ec");
        if (sealed) return nullptr; // never relabel an unrelated later error/notice
        if (blocked && (pillState == 2 || pillState == 3 || pillState == 6 || pillState == 7))
            return applied ? lumiere_interface::text("65a759c540e442b1") : lumiere_interface::text("36b87045db9f96ec");
        if (pillState == 2 || pillState == 3) {
            if (incomplete) return lumiere_interface::text("0693a782e0617c83");
            if (applied) return pillState == 2 ? lumiere_interface::text("06702ecf798bc476")
                                               : lumiere_interface::text("d75d509fc0d755a1");
            return pillState == 2 ? lumiere_interface::text("282c649df6c10917") : lumiere_interface::text("d4b365b9282f0afe");
        }
        return nullptr;
    }
};
