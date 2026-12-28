#pragma once
// Pure interface-language confirmation state. No Win32, Swift, voice or
// session state lives here, so the ACK rules can be checked synthetically.
//
// confirmed: last language Swift confirmed (bootstrap ID 0 or an ACK).
// pending:   latest physical Settings selection awaiting Swift's ACK.
// IDs are minted on the UI thread, start at 1, are never reused for the
// lifetime of one host/engine and fail closed instead of wrapping to 0.
namespace lumiere_interface_language {

struct State {
    int confirmed = 0;                 // pt-PT until Swift confirms otherwise
    bool confirmedKnown = false;
    int pending = -1;
    unsigned long long pendingId = 0;
    unsigned long long pendingGeneration = 0;
    bool pendingActive = false;
    unsigned long long nextId = 1;     // 0 is the exhausted sentinel
    unsigned long long lastIssuedId = 0;
    unsigned long long lastSettledId = 0;

    enum class Mint { invalid, noOp, issued, overflow };

    // A reselection of the confirmed language is a no-op only when nothing
    // is pending. While a request is pending it mints a fresh ID and becomes
    // the latest request, superseding the earlier one.
    constexpr Mint mint(int selected, unsigned long long generation,
                        unsigned long long& id) {
        id = 0;
        if (selected < 0 || selected >= 7) return Mint::invalid;
        if (!pendingActive && confirmedKnown && selected == confirmed)
            return Mint::noOp;
        if (nextId == 0) return Mint::overflow; // fail closed, never wrap
        id = nextId;
        lastIssuedId = id;
        nextId = id == ~0ULL ? 0 : id + 1;
        pending = selected;
        pendingId = id;
        pendingGeneration = generation;
        pendingActive = true;
        return Mint::issued;
    }

    constexpr void invalidatePending() {
        pending = -1;
        pendingId = 0;
        pendingGeneration = 0;
        pendingActive = false;
    }

    // ID 0 is bootstrap only: valid before any confirmed language, pending
    // request or issued ID. A duplicate/late bootstrap never overrides.
    // A positive ID is accepted only for the latest pending request, in the
    // same Settings presentation generation, while Settings is still open.
    // The returned index is Swift's persisted language: on success it is the
    // requested language, on refusal it is the language that remains saved.
    constexpr bool accept(int index, unsigned long long id,
                          unsigned long long generation, bool settingsOpen) {
        if (index < 0 || index >= 7) return false;
        if (id == 0) {
            if (confirmedKnown || pendingActive || lastIssuedId != 0)
                return false;
            confirmed = index;
            confirmedKnown = true;
            return true;
        }
        if (!pendingActive || id != pendingId ||
            generation != pendingGeneration || !settingsOpen)
            return false;
        confirmed = index;
        confirmedKnown = true;
        lastSettledId = id;
        invalidatePending();
        return true;
    }

    // Closing a Settings presentation invalidates its HWND, not the user's
    // already-issued persistence decision. No window handle is needed here.
    constexpr bool settleDetached(int index, unsigned long long id) {
        if (index < 0 || index >= 7 || id == 0 || pendingActive ||
            id != lastIssuedId || id <= lastSettledId) return false;
        lastSettledId = id;
        confirmed = index; // Swift's persisted value; includes explicit refusal.
        confirmedKnown = true;
        return true;
    }
};

constexpr bool detachedAckChecks() {
    State s;
    unsigned long long a = 0, b = 0;
    if (s.settleDetached(1, 0) || s.settleDetached(1, 1)) return false;
    if (!s.accept(0, 0, 0, false)) return false;
    if (s.mint(2, 1, a) != State::Mint::issued || s.settleDetached(2, a)) return false;
    s.invalidatePending();
    if (s.settleDetached(2, a + 1) || !s.settleDetached(2, a) || s.confirmed != 2) return false;
    if (s.settleDetached(3, a) || s.confirmed != 2) return false;
    if (s.mint(3, 2, b) != State::Mint::issued || s.settleDetached(4, a)) return false;
    if (!s.accept(2, b, 2, true) || s.settleDetached(3, b)) return false;
    return s.confirmed == 2; // Refusal must leave the authoritative language in place.
}
static_assert(detachedAckChecks());

constexpr bool payloadIsExactShape() {
    // The dedicated gesture is built from constants plus the decimal ID in
    // win_ui.cpp; this assertion pins the state-side ID contract.
    State s;
    unsigned long long id = 0;
    return s.mint(3, 1, id) == State::Mint::issued && id == 1 &&
           s.pending == 3 && s.pendingActive;
}
static_assert(payloadIsExactShape());

constexpr bool syntheticChecks() {
    unsigned long long id = 0;
    {   // Bootstrap, success ACK, duplicate ACK ignored.
        State s;
        if (!s.accept(3, 0, 0, false) || s.confirmed != 3) return false;
        if (s.accept(4, 0, 0, false) || s.confirmed != 3) return false;
        if (s.mint(3, 1, id) != State::Mint::noOp || id != 0) return false;
        if (s.mint(4, 1, id) != State::Mint::issued || id != 1) return false;
        if (!s.accept(4, 1, 1, true) || s.confirmed != 4 || s.pendingActive)
            return false;
        if (s.accept(0, 1, 1, true) || s.confirmed != 4) return false;
    }
    {   // Refusal ACK trusts Swift's persisted language, not the request.
        State s;
        if (!s.accept(0, 0, 0, false)) return false;
        if (s.mint(5, 7, id) != State::Mint::issued) return false;
        if (!s.accept(0, id, 7, true) || s.confirmed != 0 || s.pendingActive)
            return false;
    }
    {   // Supersede + out-of-order: 41 is stale once 42 is pending; an ACK
        // for 42 wins and a later 41 cannot revert it.
        State s;
        unsigned long long first = 0, second = 0;
        if (!s.accept(0, 0, 0, false)) return false;
        s.nextId = 41;
        if (s.mint(3, 2, first) != State::Mint::issued || first != 41)
            return false;
        if (s.mint(4, 2, second) != State::Mint::issued || second != 42)
            return false;
        if (s.accept(3, first, 2, true) || !s.pendingActive) return false;
        if (!s.accept(4, second, 2, true) || s.confirmed != 4) return false;
        if (s.accept(3, first, 2, true) || s.confirmed != 4) return false;
    }
    {   // Reselecting confirmed while pending mints a new ID; wrong
        // generation / closed Settings / future ID are ignored, pending kept.
        State s;
        unsigned long long a = 0, b = 0;
        if (!s.accept(1, 0, 0, false)) return false;
        if (s.mint(2, 3, a) != State::Mint::issued) return false;
        if (s.mint(1, 3, b) != State::Mint::issued || b != a + 1) return false;
        if (s.accept(1, b, 4, true) || !s.pendingActive) return false;
        if (s.accept(1, b, 3, false) || !s.pendingActive) return false;
        if (s.accept(1, b + 1, 3, true) || !s.pendingActive) return false;
        if (!s.accept(1, b, 3, true) || s.confirmed != 1) return false;
    }
    {   // Close invalidation: counter and confirmed survive, ACK is ignored.
        State s;
        if (!s.accept(0, 0, 0, false)) return false;
        if (s.mint(6, 9, id) != State::Mint::issued) return false;
        s.invalidatePending();
        if (s.accept(6, id, 9, true) || s.confirmed != 0) return false;
        unsigned long long next = 0;
        if (s.mint(6, 10, next) != State::Mint::issued || next != id + 1)
            return false;
    }
    {   // Bootstrap after a positive ID, and counter overflow, fail closed.
        State s;
        if (s.mint(2, 1, id) != State::Mint::issued) return false;
        if (s.accept(3, 0, 0, false)) return false;
        State full;
        full.nextId = ~0ULL;
        if (full.mint(2, 1, id) != State::Mint::issued || id != ~0ULL)
            return false;
        unsigned long long extra = 123;
        if (full.mint(3, 1, extra) != State::Mint::overflow || extra != 0 ||
            full.pending != 2)
            return false;
    }
    {   // Invalid selections never mint or disturb pending state.
        State s;
        if (!s.accept(0, 0, 0, false)) return false;
        if (s.mint(-1, 1, id) != State::Mint::invalid || s.pendingActive)
            return false;
        if (s.mint(7, 1, id) != State::Mint::invalid || s.pendingActive)
            return false;
    }
    return true;
}
static_assert(syntheticChecks());

} // namespace lumiere_interface_language
