#pragma once

// Pure policy for the Chromium/Electron accessibility wake-up.
//
// Chromium-based apps (Chrome, Edge, Electron) keep their accessibility
// tree switched off until an assistive client asks for it: a WM_GETOBJECT
// message whose lParam is UiaRootObjectId (-25) makes the browser build
// the UIA tree. Without it, ElementFromHandle succeeds but the walk sees
// only the bare window (or window + focused element), so the planner gets
// an empty page. The wake-up is one bounded, synchronous message; the
// tree may still need a moment to materialise, so a shallow first walk
// earns exactly one retry after a short delay.
//
// This header is the decision logic only (no windows.h) so the portable
// fixture can pin it. The message send itself lives in uia.cpp.
namespace lumiere_uia_a11y_wakeup {

// lParam for WM_GETOBJECT that asks a provider for its UIA root object.
// Spelled out instead of relying on UiaRootObjectId being declared by
// whichever SDK header happens to be included.
constexpr long kUiaRootObjectId = -25;

// Per-message ceiling for SendMessageTimeout. A hung target must never
// stall a snapshot: SMTO_ABORTIFHUNG plus this bound caps the cost.
constexpr unsigned kWakeTimeoutMs = 250;
// Total budget across the target window and its direct children, so a
// window with many unresponsive children cannot stack timeouts.
constexpr unsigned kWakeBudgetMs = 400;
// Direct children visited at most (the Chromium render widget is one).
constexpr int kMaxWakeChildren = 32;
// Pause before the single retry walk, giving the provider time to build
// the tree it was just asked for.
constexpr unsigned kRetryDelayMs = 150;
// A walk that produced at most this many nodes (bare window, or window
// plus the always-included focused element) counts as shallow.
constexpr int kShallowNodeThreshold = 2;

// Wake only when a tree will actually be walked: maxDepth 0 means the
// caller asked for the window alone. Never message our own process —
// a synchronous send to our own UI thread can deadlock, and our own
// windows need no wake-up.
constexpr bool shouldWake(bool windowValid, bool ownProcess, int maxDepth) {
    return windowValid && !ownProcess && maxDepth != 0;
}

// Retry once, only when the first walk succeeded but came back shallow
// and was not truncated (truncation means the tree is large, not asleep).
// nodeCount < 0 means the walk failed outright; that stays fail-closed
// instead of being retried into a possibly stale read.
constexpr bool shouldRetry(int nodeCount, bool truncated, int maxDepth,
                           bool alreadyRetried) {
    return !alreadyRetried && maxDepth != 0 && !truncated &&
           nodeCount >= 0 && nodeCount <= kShallowNodeThreshold;
}

} // namespace lumiere_uia_a11y_wakeup
