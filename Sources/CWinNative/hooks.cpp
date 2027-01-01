// Low-level keyboard/mouse hooks on a dedicated message-loop thread.
// WH_KEYBOARD_LL / WH_MOUSE_LL callbacks run in this process on the
// installing thread, so the procs find their watcher through a
// thread_local pointer set at the top of the thread proc.

#include "lumiere_win_native.h"

#include <windows.h>

#include <chrono>
#include <cmath>
#include <atomic>
#include <new>

namespace {

constexpr double kMoveMinDistancePx = 3.0;
constexpr auto kMoveMinInterval = std::chrono::milliseconds(40);

int64_t unixTimeMs() {
    FILETIME fileTime{};
    GetSystemTimeAsFileTime(&fileTime);
    ULARGE_INTEGER ticks{};
    ticks.LowPart = fileTime.dwLowDateTime;
    ticks.HighPart = fileTime.dwHighDateTime;
    // FILETIME counts 100 ns intervals since 1601-01-01; Unix epoch is
    // 11644473600 s later.
    ticks.QuadPart -= 116444736000000000ULL;
    return static_cast<int64_t>(ticks.QuadPart / 10000ULL);
}

// Even if Windows never returns from installation, repeated starts may not
// create an unbounded queue of native workers. A refused start emits no input.
constexpr unsigned kMaxPendingInstalls = 4;
std::atomic<unsigned> g_pendingInstalls{0};

bool reserveInstallSlot() {
    unsigned used = g_pendingInstalls.load(std::memory_order_relaxed);
    while (used < kMaxPendingInstalls) {
        if (g_pendingInstalls.compare_exchange_weak(used, used + 1, std::memory_order_acq_rel)) return true;
    }
    return false;
}

struct HookWatcher {
    DWORD threadId = 0;
    HANDLE thread = nullptr;
    HANDLE readyEvent = nullptr;
    HANDLE stopEvent = nullptr;
    std::atomic<bool> installed{false};
    // An unsuccessful startup never arms callbacks; a timed-out installer
    // can return without joining a blocked OS call or retaining Swift state.
    std::atomic<bool> armed{false};
    std::atomic<bool> installSlot{true};
    std::atomic<unsigned> owners{1}; // caller and, after launch, worker
    bool escapeHeld = false; // hook thread only
    HHOOK keyboardHook = nullptr;
    HHOOK mouseHook = nullptr;
    uintptr_t agentTag = 0;
    lumiere_win_input_callback callback = nullptr;
    void* context = nullptr;
    // Move-throttle state; only touched on the hook thread.
    bool hasLastMove = false;
    LONG lastMoveX = 0;
    LONG lastMoveY = 0;
    std::chrono::steady_clock::time_point lastMoveTime{};
};

void releaseInstallSlot(HookWatcher* w) {
    if (w->installSlot.exchange(false)) g_pendingInstalls.fetch_sub(1, std::memory_order_acq_rel);
}

void releaseWatcher(HookWatcher* w) {
    if (w->owners.fetch_sub(1, std::memory_order_acq_rel) != 1) return;
    releaseInstallSlot(w); // event/thread allocation failure before worker startup
    if (w->thread) CloseHandle(w->thread);
    if (w->readyEvent) CloseHandle(w->readyEvent);
    if (w->stopEvent) CloseHandle(w->stopEvent);
    delete w;
}

thread_local HookWatcher* t_hookWatcher = nullptr;

bool keyboardIsInjectedOrOurs(const KBDLLHOOKSTRUCT* kb, uintptr_t agentTag) {
    // LLKHF_INJECTED is 0x10; 0x01 is LLKHF_EXTENDED and must not be tested.
    if ((kb->flags & (LLKHF_INJECTED | LLKHF_LOWER_IL_INJECTED)) != 0) return true;
    return agentTag != 0 && kb->dwExtraInfo == agentTag;
}

bool mouseIsInjectedOrOurs(const MSLLHOOKSTRUCT* ms, uintptr_t agentTag) {
    if ((ms->flags & (LLMHF_INJECTED | LLMHF_LOWER_IL_INJECTED)) != 0) return true;
    return agentTag != 0 && ms->dwExtraInfo == agentTag;
}

LRESULT CALLBACK keyboardProc(int nCode, WPARAM wParam, LPARAM lParam) {
    HookWatcher* watcher = t_hookWatcher;
    if (nCode == HC_ACTION && watcher && watcher->armed.load(std::memory_order_acquire) && watcher->callback) {
        const auto* kb = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lParam);
        const bool trusted = !keyboardIsInjectedOrOurs(kb, watcher->agentTag);
        if (trusted && kb->vkCode == VK_ESCAPE && (wParam == WM_KEYUP || wParam == WM_SYSKEYUP))
            watcher->escapeHeld = false;
        if (trusted && (wParam == WM_KEYDOWN || wParam == WM_SYSKEYDOWN) &&
            (kb->vkCode != VK_ESCAPE || !watcher->escapeHeld)) {
            if (kb->vkCode == VK_ESCAPE) watcher->escapeHeld = true;
            POINT point{};
            GetCursorPos(&point);
            const int kind = kb->vkCode == VK_ESCAPE ? 0 : 3;
            watcher->callback(kind, static_cast<double>(point.x), static_cast<double>(point.y),
                              unixTimeMs(), watcher->context);
        }
    }
    return CallNextHookEx(nullptr, nCode, wParam, lParam);
}

LRESULT CALLBACK mouseProc(int nCode, WPARAM wParam, LPARAM lParam) {
    HookWatcher* watcher = t_hookWatcher;
    if (nCode == HC_ACTION && watcher && watcher->armed.load(std::memory_order_acquire) && watcher->callback) {
        const auto* ms = reinterpret_cast<const MSLLHOOKSTRUCT*>(lParam);
        if (!mouseIsInjectedOrOurs(ms, watcher->agentTag)) {
            if (wParam == WM_MOUSEWHEEL || wParam == WM_MOUSEHWHEEL) {
                watcher->callback(4, static_cast<double>(ms->pt.x), static_cast<double>(ms->pt.y),
                                  unixTimeMs(), watcher->context);
            } else if (wParam == WM_LBUTTONDOWN || wParam == WM_RBUTTONDOWN ||
                       wParam == WM_MBUTTONDOWN || wParam == WM_XBUTTONDOWN) {
                watcher->callback(2, static_cast<double>(ms->pt.x), static_cast<double>(ms->pt.y),
                                  unixTimeMs(), watcher->context);
                watcher->lastMoveTime = std::chrono::steady_clock::now();
            } else if (wParam == WM_MOUSEMOVE) {
                const auto now = std::chrono::steady_clock::now();
                if (!watcher->hasLastMove) {
                    // First observed move only establishes the baseline;
                    // comparing against (0,0) would emit a phantom move.
                    watcher->lastMoveX = ms->pt.x;
                    watcher->lastMoveY = ms->pt.y;
                    watcher->hasLastMove = true;
                    watcher->lastMoveTime = now;
                } else {
                    const double dx = static_cast<double>(ms->pt.x - watcher->lastMoveX);
                    const double dy = static_cast<double>(ms->pt.y - watcher->lastMoveY);
                    const bool movedFar = (dx * dx + dy * dy) >= kMoveMinDistancePx * kMoveMinDistancePx;
                    if (movedFar && now - watcher->lastMoveTime >= kMoveMinInterval) {
                        watcher->callback(1, static_cast<double>(ms->pt.x), static_cast<double>(ms->pt.y),
                                          unixTimeMs(), watcher->context);
                        watcher->lastMoveX = ms->pt.x;
                        watcher->lastMoveY = ms->pt.y;
                        watcher->lastMoveTime = now;
                    }
                }
            }
        }
    }
    return CallNextHookEx(nullptr, nCode, wParam, lParam);
}

DWORD WINAPI hookThreadProc(LPVOID param) {
    HookWatcher* watcher = static_cast<HookWatcher*>(param);
    t_hookWatcher = watcher;

    POINT cursor{};
    GetCursorPos(&cursor);
    watcher->lastMoveX = cursor.x;
    watcher->lastMoveY = cursor.y;
    watcher->lastMoveTime = std::chrono::steady_clock::now();

    watcher->keyboardHook = SetWindowsHookExW(WH_KEYBOARD_LL, keyboardProc, GetModuleHandleW(nullptr), 0);
    watcher->mouseHook = SetWindowsHookExW(WH_MOUSE_LL, mouseProc, GetModuleHandleW(nullptr), 0);
    releaseInstallSlot(watcher);
    const bool ready = watcher->keyboardHook && watcher->mouseHook;
    watcher->installed.store(ready, std::memory_order_release);
    SetEvent(watcher->readyEvent);

    // A stop event is observable even before the message queue exists.
    // Recheck the event between messages; an input storm cannot starve stop.
    if (ready) {
        MSG message{};
        bool quit = false;
        while (!quit && MsgWaitForMultipleObjectsEx(1, &watcher->stopEvent, INFINITE,
            QS_ALLINPUT, MWMO_INPUTAVAILABLE) == WAIT_OBJECT_0 + 1) {
            while (WaitForSingleObject(watcher->stopEvent, 0) == WAIT_TIMEOUT &&
                   PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
                if (message.message == WM_QUIT) { quit = true; break; }
                TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
    }
    watcher->installed.store(false, std::memory_order_release);
    if (watcher->keyboardHook) UnhookWindowsHookEx(watcher->keyboardHook);
    if (watcher->mouseHook) UnhookWindowsHookEx(watcher->mouseHook);
    watcher->keyboardHook = nullptr;
    watcher->mouseHook = nullptr;
    t_hookWatcher = nullptr;
    releaseWatcher(watcher);
    return 0;
}

} // namespace

extern "C" {

void* lumiere_win_hooks_start(uintptr_t agent_tag, lumiere_win_input_callback callback, void* context) {
    if (!callback || !reserveInstallSlot()) return nullptr;
    auto* watcher = new(std::nothrow) HookWatcher();
    if (!watcher) { g_pendingInstalls.fetch_sub(1); return nullptr; }
    watcher->agentTag = agent_tag;
    watcher->callback = callback;
    watcher->context = context;
    watcher->readyEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    watcher->stopEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (watcher->readyEvent && watcher->stopEvent) {
        watcher->owners.fetch_add(1, std::memory_order_relaxed);
        watcher->thread = CreateThread(nullptr, 0, hookThreadProc, watcher, 0, &watcher->threadId);
        if (!watcher->thread) releaseWatcher(watcher); // no worker took its reference
        if (watcher->thread &&
            WaitForSingleObject(watcher->readyEvent, 5000) == WAIT_OBJECT_0 &&
            watcher->installed.load(std::memory_order_acquire)) {
            watcher->armed.store(true, std::memory_order_release);
            return watcher;
        }
    }
    // No callback was permitted. The worker keeps its own native state until
    // exit, even if it is still inside a slow hook installation.
    if (watcher->stopEvent) SetEvent(watcher->stopEvent);
    releaseWatcher(watcher);
    return nullptr;
}

int lumiere_win_hooks_is_live(void* handle) {
    auto* watcher = static_cast<HookWatcher*>(handle);
    return watcher && watcher->installed.load(std::memory_order_acquire) &&
           watcher->thread && WaitForSingleObject(watcher->thread, 0) == WAIT_TIMEOUT;
}

void lumiere_win_hooks_stop(void* handle) {
    auto* watcher = static_cast<HookWatcher*>(handle);
    if (!watcher) return;
    watcher->armed.store(false, std::memory_order_release);
    if (watcher->stopEvent) SetEvent(watcher->stopEvent);
    // Caller retires an installed watcher off its callback thread. No callback
    // context/handles may be released while that thread can still use them.
    if (watcher->thread) WaitForSingleObject(watcher->thread, INFINITE);
    releaseWatcher(watcher);
}

} // extern "C"
