#pragma once

// Pure policy for trusting the batched UIA cache in the snapshot walk.
//
// The walk already batches: the tree walker fetches each child/sibling
// with GetFirstChildElementBuildCache / GetNextSiblingElementBuildCache
// and the root (and any non-walked element) with BuildUpdatedCache, so
// every property readNode consumes arrives in that one cross-process
// call per visited node. Widening the cache request to TreeScope_Children
// or TreeScope_Subtree (FindAllBuildCache / GetCachedChildren) would cut
// the per-node walker calls, but UIA offers no result-count limit on
// those APIs: the provider would fetch every sibling/descendant —
// including values of nodes past the visit budget, past maxDepth, off
// screen, or past the walk deadline — in one uninterruptible call. That
// breaks the walk's bounded-visit, deadline and privacy invariants, so
// the request stays TreeScope_Element and the walker call is the batch.
//
// What remained unbatched was readNode re-reading live, per node, values
// the batch had just supplied: an empty cached Name triggered a
// get_CurrentName round trip for every unnamed element (panes, groups
// and custom controls are usually unnamed, so this roughly doubled the
// cross-process calls of a typical walk). An empty BSTR supplied by the
// provider is a value, not a cache miss. Live fallbacks are therefore
// kept only where they can still add information: the cache build
// failed, or the cached read did not supply the value. Identity
// (RuntimeId) and privacy (IsPassword) fallbacks are not governed here
// and stay unconditional in uia.cpp.
//
// This header is decision logic only (no windows.h) so the portable
// fixture can pin it. The COM calls themselves live in uia.cpp.
namespace lumiere_uia_cache_policy {

// What the batched cache supplied for one property.
enum class CachedValue {
    supplied,   // provider supplied a usable value (possibly empty)
    missing,    // no cached value: build failed, unsupported, not cached
    malformed,  // provider supplied a value of an unusable shape
};

// Re-read Name live only when the batch cannot vouch for the empty
// result: no cache was built for this element, or the cached read did
// not supply a BSTR. A supplied empty name is trusted as-is.
constexpr bool liveNameFallback(bool cacheBuilt, bool cachedNameSupplied,
                                bool nameEmpty) {
    return nameEmpty && !(cacheBuilt && cachedNameSupplied);
}

// Re-read BoundingRectangle live whenever the cached rectangle is not
// usable. Unlike an empty name, a missing/malformed rectangle can
// still be repaired by the live integer RECT (action geometry only;
// it never substitutes for the fractional privacy mask).
constexpr bool liveRectFallback(CachedValue cachedRect) {
    return cachedRect != CachedValue::supplied;
}

} // namespace lumiere_uia_cache_policy
