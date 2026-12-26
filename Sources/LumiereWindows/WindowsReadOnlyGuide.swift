import Foundation
import LumiereCore

/// Text typed into the invocation bar, never planner output or a spoken
/// transcript. Once recognised, even an invalid/empty request stays local.
enum WindowsReadOnlyGuide {
    enum Request: Equatable, Sendable { case invalid, target(name: String, group: String?) }
    enum Response: Equatable, Sendable { case unavailable, ambiguous, marked(Rect) }

    static func parse(_ text: String) -> Request? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let matches: (String) -> Bool = { candidate in
            guard lower.hasPrefix(candidate) else { return false }
            guard let next = lower.dropFirst(candidate.count).unicodeScalars.first else { return true }
            // Only a longer word (e.g. /guias) is not the local marker.
            return !CharacterSet.alphanumerics.contains(next)
        }
        guard let prefix = ["/guia", "mostra-me onde fica"].first(where: matches) else {
            // Reserve malformed spellings of the spaced command too.
            let words = lower.unicodeScalars.split { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }
            let folded = words.map(String.init).joined(separator: " ")
            let marker = "mostra-me onde fica"
            if folded.hasPrefix(marker) {
                let next = folded.dropFirst(marker.count).unicodeScalars.first
                if next.map({ !CharacterSet.alphanumerics.contains($0) }) ?? true { return .invalid }
            }
            return nil
        }
        let suffix = text.dropFirst(prefix.count)
        guard text.count <= 220, suffix.isEmpty || suffix.first == ":" || suffix.first == " ",
              !text.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || (CharacterSet.whitespacesAndNewlines.contains($0) && $0.value != 32)
              }) else { return .invalid }
        var rest = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        if rest.first == ":" { rest.removeFirst() }
        let parts = rest.components(separatedBy: " > ").map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.count <= 100 && !$0.contains(">") }) else { return .invalid }
        return .target(name: parts.last!, group: parts.count == 2 ? parts.first : nil)
    }

    private static func key(_ name: String?) -> String {
        (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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
