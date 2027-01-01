import Foundation
import LumiereCore

/// Snapshot-scoped short ID (`e1`, `e2`, ...) resolution, as a pure
/// value so the map/generation rules are testable without UIA.
///
/// Rules (fail closed everywhere):
/// - The map is built from every decoded node with an unambiguous
///   runtime ID, before any offscreen/role filtering, so a filtered
///   parent still resolves and a filtered snapshot never leaves a
///   partial map behind.
/// - Every record bumps a monotonic generation. Resolving a short ID
///   requires the generation that issued it; a short ID from an older
///   snapshot never resolves to its new owner.
/// - An approved element carries its identity with it: resolution
///   uses `nativeID` directly and does not consult the map at all,
///   so a newer snapshot cannot retarget an approved mutation.
/// - A short-format ID (`e` + digits) outside the map is refused,
///   never passed through as a runtime ID. Raw fallback exists only
///   for runtime-format IDs (comma-separated signed integers, as
///   produced by the CWinUIA bridge) from native callers such as
///   element-at-point or focused-element reads.
/// - Empty/duplicate runtime IDs are absent from the map, and an
///   approved element with a short ID but no `nativeID` is refused.
///
/// The reader owns one of these behind its existing lock and replaces
/// it wholesale per snapshot, exactly as it replaced the dictionary.
struct WindowsShortIDMap {
    private(set) var generation: UInt64 = 0
    private var map: [ElementID: String] = [:]

    /// Record a snapshot's nodes; returns the new generation.
    @discardableResult
    mutating func record(_ nodes: [WindowsSnapshotElementJSON]) -> UInt64 {
        generation &+= 1
        var next: [ElementID: String] = [:]
        for (index, nativeID) in WindowsSnapshotProjection.unambiguousNativeIDs(nodes) {
            next[WindowsSnapshotProjection.shortID(at: index)] = nativeID.rawValue
        }
        map = next
        return generation
    }

    /// Runtime ID for a short ID issued by `generation`, or a raw
    /// runtime-format ID from a native caller. Nil means refuse.
    func resolve(_ element: ElementID, generation expected: UInt64) -> String? {
        if Self.isShortID(element.rawValue) {
            guard expected == generation else { return nil }
            return map[element]
        }
        return Self.isRuntimeID(element.rawValue) ? element.rawValue : nil
    }

    /// Runtime ID for an approved element, travelling with the call.
    /// Independent of the current map and generation.
    func resolve(approved: ScreenElement) -> String? {
        if let nativeID = approved.nativeID { return nativeID.rawValue }
        // No native identity: only a raw runtime-format ID (native
        // caller path) may proceed; a short ID here means empty or
        // duplicate runtime ID at snapshot time, and must refuse.
        return Self.isRuntimeID(approved.id.rawValue) ? approved.id.rawValue : nil
    }

    static func isShortID(_ raw: String) -> Bool {
        raw.count >= 2 && raw.first == "e" &&
            raw.dropFirst().allSatisfy { $0.isNumber && $0.isASCII }
    }

    static func isRuntimeID(_ raw: String) -> Bool {
        guard !raw.isEmpty else { return false }
        return raw.split(separator: ",", omittingEmptySubsequences: false)
            .allSatisfy { part in
                let digits = part.hasPrefix("-") ? part.dropFirst() : part[...]
                return !digits.isEmpty &&
                    digits.allSatisfy { $0.isNumber && $0.isASCII }
            }
    }
}

/// Reader-owned identity state: the snapshot map above plus pinned
/// elements, behind one lock.
///
/// Pinned IDs (`pin-N`, mirroring the Mac reader) are minted by `pin`
/// for one approved element and keep naming that element's runtime ID
/// across later snapshots, however those snapshots reuse `eN`. A
/// mutation addressed by `pin-N` therefore hits the approved element
/// or refuses; a newer snapshot cannot rebind it to another element.
/// Pin IDs are never reused within a reader, so an evicted pin fails
/// closed instead of naming a newer element.
///
/// ElementID-only mutation resolution (`resolveForMutation`) accepts
/// only a pinned ID or a raw runtime-format ID. A bare short ID
/// carries no generation and no approved identity, so it refuses:
/// resolving it through the latest map is exactly the race where a
/// snapshot taken between pin and perform retargets the mutation.
final class WindowsElementIdentityRegistry: @unchecked Sendable {
    struct PinnedEntry: Sendable {
        var runtimeID: String
        var approved: ScreenElement
    }

    /// Pinned handles kept at once; the executor acts on one at a time.
    static let maximumPinnedHandles = 8

    private let lock = NSLock()
    private var map = WindowsShortIDMap()
    private var nextPinIndex = 0
    private var pinned: [(id: ElementID, entry: PinnedEntry)] = []

    @discardableResult
    func recordSnapshot(_ nodes: [WindowsSnapshotElementJSON]) -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        return map.record(nodes)
    }

    var generation: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return map.generation
    }

    /// Generation-scoped short-ID resolution, for callers that hold
    /// the generation that issued the ID. Nil means refuse.
    func resolve(_ element: ElementID, generation: UInt64) -> String? {
        lock.lock(); defer { lock.unlock() }
        return map.resolve(element, generation: generation)
    }

    /// Runtime ID for an ElementID-only mutation, or nil to refuse.
    /// Returns the pinned entry too when the ID is a pin, so the
    /// caller can fence the mutation against the approved element.
    func resolveForMutation(_ element: ElementID) -> (runtimeID: String, pinned: PinnedEntry?)? {
        lock.lock(); defer { lock.unlock() }
        if ScreenElement.isPinnedID(element.rawValue) {
            guard let entry = pinned.first(where: { $0.id == element })?.entry else { return nil }
            return (entry.runtimeID, entry)
        }
        if WindowsShortIDMap.isShortID(element.rawValue) { return nil }
        return WindowsShortIDMap.isRuntimeID(element.rawValue) ? (element.rawValue, nil) : nil
    }

    func pinnedEntry(for element: ElementID) -> PinnedEntry? {
        lock.lock(); defer { lock.unlock() }
        return pinned.first { $0.id == element }?.entry
    }

    /// Mints a fresh pinned ID for an approved element.
    func registerPin(runtimeID: String, approved: ScreenElement) -> ElementID {
        lock.lock(); defer { lock.unlock() }
        nextPinIndex += 1
        let id = ElementID(rawValue: "pin-\(nextPinIndex)")
        var recorded = approved
        recorded.id = id
        recorded.nativeID = ElementID(rawValue: runtimeID)
        pinned.append((id, PinnedEntry(runtimeID: runtimeID, approved: recorded)))
        if pinned.count > Self.maximumPinnedHandles { pinned.removeFirst() }
        return id
    }

    /// Re-pinning an already pinned element keeps its ID and refreshes
    /// the recorded attributes the mutation fence compares against.
    func refreshPin(_ id: ElementID, live: ScreenElement) {
        lock.lock(); defer { lock.unlock() }
        guard let index = pinned.firstIndex(where: { $0.id == id }) else { return }
        pinned[index].entry.approved = live
    }
}
