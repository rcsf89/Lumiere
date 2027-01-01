import Foundation
import LumiereCore

/// Text typed into the invocation bar, never planner output or a spoken
/// transcript. Once recognised, even an invalid/empty request stays local.
enum WindowsReadOnlyGuide {
    enum Request: Equatable, Sendable { case invalid, target(name: String, group: String?) }
    enum Response: Equatable, Sendable { case unavailable, ambiguous, marked(Rect) }

    // Typed protocol tokens, not translations selected by the current UI or voice language.
    // The local router must consume any recognised marker even when its arguments are invalid.
    private static let slashMarkers = ["/guia", "/guide", "/guía", "/repérer", "/zeigen", "/ガイド", "/定位"]
    private static let phrase = "mostra-me onde fica"

    private static func startsMarker(_ lower: String, _ marker: String) -> Bool {
        guard lower.hasPrefix(marker) else { return false }
        guard let next = lower.dropFirst(marker.count).unicodeScalars.first else { return true }
        // IMEs often adjoin a target to the CJK token: keep it local but reject
        // the missing separator. Longer Latin words such as /guias stay ordinary input.
        if marker == "/ガイド" || marker == "/定位" { return true }
        return !CharacterSet.alphanumerics.contains(next)
    }

    private static func badScalar(_ s: Unicode.Scalar) -> Bool {
        s.properties.generalCategory == .format || CharacterSet.controlCharacters.contains(s) ||
            (CharacterSet.whitespacesAndNewlines.contains(s) && s.value != 32)
    }

    static func parse(_ raw: String) -> Request? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Do not normalise or lower-case ordinary input just to rule out a typed shortcut.
        guard let first = trimmed.first, first == "/" || first == "／" || first == "M" || first == "m" else { return nil }
        let text = trimmed.precomposedStringWithCanonicalMapping
        let lower = text.lowercased()
        let marker = slashMarkers.first { startsMarker(lower, $0) } ?? (startsMarker(lower, phrase) ? phrase : nil)
        guard let marker else {
            // Reserve common malformed boundaries; never normalise them into a usable command.
            // In particular a full-width slash or a space/formatting mark after the slash is invalid.
            if first == "/" || first == "／" {
                let tail = String(lower.dropFirst()).unicodeScalars.drop(while: {
                    CharacterSet.whitespacesAndNewlines.contains($0) || badScalar($0)
                }).filter { $0.properties.generalCategory != .format }
                let candidate = "/" + String(String.UnicodeScalarView(tail))
                if slashMarkers.contains(where: { startsMarker(candidate, $0) }) { return .invalid }
            } else {
                let words = lower.unicodeScalars.split { CharacterSet.whitespacesAndNewlines.contains($0) || badScalar($0) }
                if startsMarker(words.map(String.init).joined(separator: " "), phrase) { return .invalid }
            }
            return nil
        }

        let suffix = text.dropFirst(marker.count)
        guard text.count <= 220, suffix.isEmpty || suffix.first == ":" || suffix.first == " ",
              !raw.unicodeScalars.contains(where: badScalar) else { return .invalid }
        var rest = String(suffix).trimmingCharacters(in: .whitespaces)
        if rest.first == ":" {
            rest.removeFirst()
            rest = rest.trimmingCharacters(in: .whitespaces)
        }
        guard rest.first != ":", rest.first != "：", !rest.contains("＞") else { return .invalid }
        let parts = rest.components(separatedBy: " > ").map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.count <= 100 && !$0.contains(">") }) else { return .invalid }
        return .target(name: parts.last!, group: parts.count == 2 ? parts.first : nil)
    }

    private static func key(_ name: String?) -> String {
        (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }

    static func resolve(_ request: Request, in tree: AccessibilitySnapshot, scope: WindowCaptureIdentity) -> Response {
        guard case let .target(wanted, group) = request, tree.windowCaptureIdentity == scope, tree.app.pid == scope.pid,
              !tree.truncated, !tree.elements.isEmpty, !KnownApplications.isPasswordManager(tree.app.bundleID, name: tree.app.name),
              !tree.elements.contains(where: { $0.subrole == "AXSecureTextField" }) else { return .unavailable }

        var nodes: [ElementID: ScreenElement] = [:]
        for node in tree.elements {
            guard !node.id.rawValue.isEmpty, nodes.updateValue(node, forKey: node.id) == nil else { return .unavailable }
        }
        let supports: Set<ElementRole> = [.button, .checkbox, .link, .radio, .tab, .menuItem, .popUpButton]
        let labels: Set<ElementRole> = [.group, .toolbar, .menu, .list]
        let wantedName = key(wanted)
        let wantedGroup = group.map { key($0) }
        var matches: [ScreenElement] = []
        for node in tree.elements where supports.contains(node.role) && node.app?.pid == scope.pid
                && (key(node.title) == wantedName || key(node.label) == wantedName) {
            if let wantedGroup {
                var parent = node.parent
                var visited = Set<ElementID>([node.id])
                var hasGroup = false
                while let id = parent {
                    // A broken chain must not silently turn two choices into one.
                    guard visited.count <= 32, visited.insert(id).inserted, let p = nodes[id], p.app?.pid == scope.pid else { return .unavailable }
                    if labels.contains(p.role), key(p.title) == wantedGroup || key(p.label) == wantedGroup { hasGroup = true }
                    parent = p.parent
                }
                if !hasGroup { continue }
            }
            matches.append(node)
        }
        guard matches.count <= 1 else { return .ambiguous }
        guard let match = matches.first, match.isEnabled, let rect = match.frame,
              [rect.minX, rect.minY, rect.maxX, rect.maxY].allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }),
              (1...2048).contains(rect.size.width), (1...2048).contains(rect.size.height),
              rect.minX >= scope.frame.minX, rect.minY >= scope.frame.minY,
              rect.maxX <= scope.frame.maxX, rect.maxY <= scope.frame.maxY else { return .unavailable }
        return .marked(rect)
    }
}
