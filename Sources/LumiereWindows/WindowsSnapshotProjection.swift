import Foundation
import LumiereCore

/// Native JSON values. UIA reports a signed 32-bit process ID; reject a
/// malformed larger integer during decoding rather than trapping in projection.
struct WindowsSnapshotElementJSON: Decodable {
    var id: String
    var name: String
    var role: String
    var rect: [Double]?
    var privacyRect: [Double]?
    var enabled: Bool
    var focusable: Bool
    var focused: Bool
    var offscreen: Bool
    var password: Bool
    var value: String?
    var depth: Int
    var parent: Int?
    var pid: Int32
    var className: String
    var help: String?
    var selected: Bool?
    var actions: [String]?
    var framework: String
    var automationID: String
    /// The root of a web page; `value` is its address.
    var web: Bool
    var dialog: Bool
    var scrolls: Bool
    var multiline: Bool
    var toggle: Int?
    /// Value, minimum and maximum.
    var range: [Double]?

    enum CodingKeys: String, CodingKey {
        case id, name, role, rect, enabled, focusable, focused, offscreen, password, value, depth, parent, pid
        case help, selected, actions, framework, web, dialog, scrolls, multiline, toggle, range
        case privacyRect = "privacy_rect"
        case automationID = "automation_id"
        case className = "class_name"
    }
}

struct WindowsSnapshotJSON: Decodable {
    var truncated: Bool
    var offscreenLeftOut: Bool
    var focusedId: String?
    var elements: [WindowsSnapshotElementJSON]

    enum CodingKeys: String, CodingKey {
        case truncated, elements
        case offscreenLeftOut = "offscreen_left_out"
        case focusedId = "focused_id"
    }
}

/// Snapshot projection with short, snapshot-scoped IDs (`e1`, `e2`, ...)
/// mirroring the Mac reader, so the planner grammar's `@eN` tokens are
/// what the model actually sees instead of raw UIA runtime IDs.
///
/// Invariants:
/// - Short IDs are assigned by original read order to every node before
///   filtering, so parent links stay consistent even when a parent is
///   filtered out; no reparenting.
/// - The runtime ID survives only in `ScreenElement.nativeID`, and only
///   when it is non-empty and unique in this snapshot. Empty or
///   duplicate runtime IDs get `nativeID == nil`: distinct short IDs,
///   never a silent collision, and native mutation must refuse.
/// - Short IDs mean nothing across snapshots; exact identity checks
///   compare `nativeID`, never `id`.
enum WindowsSnapshotProjection {
    static func shortID(at index: Int) -> ElementID {
        ElementID(rawValue: "e\(index + 1)")
    }

    /// Runtime IDs that may serve as native identity: non-empty, unique.
    static func unambiguousNativeIDs(_ nodes: [WindowsSnapshotElementJSON]) -> [Int: ElementID] {
        var counts: [String: Int] = [:]
        for node in nodes where !node.id.isEmpty { counts[node.id, default: 0] += 1 }
        var result: [Int: ElementID] = [:]
        for (index, node) in nodes.enumerated() where counts[node.id] == 1 {
            result[index] = ElementID(rawValue: node.id)
        }
        return result
    }

    static func ordinary(_ nodes: [WindowsSnapshotElementJSON], includeOffscreen: Bool,
                         roles: Set<ElementRole>?,
                         build: (WindowsSnapshotElementJSON, ElementID, ElementID?) -> ScreenElement) -> [ScreenElement] {
        let nativeIDs = unambiguousNativeIDs(nodes)
        var result: [ScreenElement] = []
        result.reserveCapacity(nodes.count)
        for (index, node) in nodes.enumerated() {
            let parent = node.parent.flatMap { parentIndex in
                nodes.indices.contains(parentIndex) ? shortID(at: parentIndex) : nil
            }
            // Construct every node, in the same original order as before,
            // keeping per-snapshot app metadata resolution and its caching
            // identical even for offscreen or role-filtered elements.
            var element = build(node, shortID(at: index), parent)
            element.nativeID = nativeIDs[index]
            if !includeOffscreen && node.offscreen { continue }
            if let roles, !roles.contains(element.role) { continue }
            result.append(element)
        }
        return result
    }

    /// Short ID for a runtime focused ID, only when it names exactly one
    /// node in this snapshot; otherwise nil rather than a guess.
    static func focusedShortID(_ focusedRuntimeID: String?,
                               in nodes: [WindowsSnapshotElementJSON]) -> ElementID? {
        guard let focusedRuntimeID, !focusedRuntimeID.isEmpty else { return nil }
        let matches = nodes.indices.filter { nodes[$0].id == focusedRuntimeID }
        guard matches.count == 1, let index = matches.first else { return nil }
        return shortID(at: index)
    }
}
