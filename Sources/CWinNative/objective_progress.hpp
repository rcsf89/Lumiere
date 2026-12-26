#pragma once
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

    std::uint64_t admitText() {
        invalidate();
        if (issued != UINT64_MAX) admission = ++issued; // exhaustion fails closed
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
        if (pillState == 8 && permitsCompletion()) return L"A\u00e7\u00e3o local conclu\u00edda";
        if (sealed) return nullptr; // never relabel an unrelated later error/notice
        if (blocked && (pillState == 2 || pillState == 3 || pillState == 6 || pillState == 7))
            return applied ? L"A\u00e7\u00e3o bloqueada; houve efeito local" : L"A\u00e7\u00e3o bloqueada";
        if (pillState == 2 || pillState == 3) {
            if (incomplete) return L"Pedido em curso; a\u00e7\u00e3o por verificar";
            if (applied) return pillState == 2 ? L"A pensar \u00b7 a\u00e7\u00e3o local aplicada"
                                               : L"A trabalhar \u00b7 a\u00e7\u00e3o local aplicada";
            return pillState == 2 ? L"A pensar \u00b7 pedido pendente" : L"A trabalhar \u00b7 pedido em curso";
        }
        return nullptr;
    }
};
