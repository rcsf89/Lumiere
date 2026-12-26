#pragma once
#include <string>

// UI-thread-only, fixed-size state. No model plans, text, counts, percentages,
// persistence or action callbacks. An incomplete goal cannot turn into success
// because another part had a local effect.
struct LumiereObjectiveProgress {
    std::string turn, retired;
    bool applied = false, blocked = false, sealed = false, revoked = false;

    void invalidate() {
        if (!turn.empty()) retired = turn;
        turn.clear(); applied = blocked = sealed = false; revoked = true;
    }

    bool accept(int event, const std::string& id) {
        if (id.size() != 36) return false;
        if (event == 1) {
            if (id == turn || id == retired) return false; // a replay cannot reopen a sealed turn
            if (!turn.empty()) retired = turn;
            turn = id; applied = blocked = sealed = revoked = false; return true;
        }
        if (id != turn) return false;
        if (event == 4) { invalidate(); return true; }
        if (sealed) return false;
        if (event == 2 && !applied) { applied = true; return true; }
        if (event == 3 && !blocked) { blocked = true; return true; }
        if (event == 5) { sealed = true; return true; }
        return false;
    }

    bool permitsCompletion() const {
        return !revoked && !turn.empty() && applied && !blocked;
    }

    // Only these literal strings may reach Narrator. The original error/notice
    // remains below the title. Never override a live confirmation or an answer.
    const wchar_t* caption(int pillState) const {
        if (turn.empty()) return nullptr;
        if (blocked && (pillState == 2 || pillState == 3 || pillState == 6 || pillState == 7))
            return applied ? L"A\u00e7\u00e3o bloqueada; houve efeito local" : L"A\u00e7\u00e3o bloqueada";
        if (!sealed && (pillState == 2 || pillState == 3)) {
            if (applied) return pillState == 2 ? L"A pensar \u00b7 a\u00e7\u00e3o local aplicada"
                                               : L"A trabalhar \u00b7 a\u00e7\u00e3o local aplicada";
            return pillState == 2 ? L"A pensar \u00b7 pedido pendente" : L"A trabalhar \u00b7 pedido em curso";
        }
        if (pillState == 8 && applied && !blocked) return L"A\u00e7\u00e3o local conclu\u00edda";
        return nullptr;
    }
};
