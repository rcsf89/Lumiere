import Foundation
import LumiereCore
import LumierePlatform

/// What a scroll that names no target scrolls, and where the wheel goes.
struct ScrollChoice: Equatable, Sendable {
    /// The element scrolled: a scrollable area, or the front window (or its sheet) when none is readable.
    var area: ScreenElement
    /// The part of it that is visible: inside its window, its scrolled ancestors and one screen.
    var visible: Rect
    /// Where the wheel goes.
    var point: Point
    /// Verified Windows snapshots have lifetime-stable native runtime IDs.
    /// No identity is claimed for ordinary reading-order IDs.
    var boundWindow: WindowCaptureIdentity? = nil

    var anchor: ScrollAnchor {
        ScrollAnchor(rawRole: area.rawRole, title: area.title, label: area.label, pid: area.app?.pid, visible: visible,
                     boundWindow: boundWindow, stableID: boundWindow == nil ? nil : area.id)
    }
}

/// How an area chosen once is found again in a later reading. Ids are reading order, so they name nothing, and a
/// page's own frame moves as it scrolls: what stays is the part of the screen it shows.
struct ScrollAnchor: Equatable, Sendable {
    var rawRole: String
    var title: String?
    var label: String?
    var pid: Int32?
    var visible: Rect
    var boundWindow: WindowCaptureIdentity? = nil
    var stableID: ElementID? = nil
}

/// Chooses the scrollable area of the front window for a scroll without a target, from the reading already made.
/// Pure: no accessibility request and no capture.
enum ScrollAreaChooser {
    /// The least share of its window a focused area has to fill to be taken for what the person is reading.
    static let reasonableShare = 0.15
    /// Under this share of the window's width, a list at the side is narrow.
    static let narrowShare = 0.35
    /// A text area shorter than this holds a line or two: it is a field, not a text to scroll.
    static let longTextHeight = 80.0

    private static let areaRawRoles: Set<String> = [
        "AXScrollArea", "AXWebArea", "AXTable", "AXOutline", "AXList", "AXTextArea",
    ]
    private static let modalSubroles: Set<String> = [
        "AXDialog", "AXSystemDialog", "AXApplicationDialog", "AXApplicationAlertDialog",
    ]

    private struct Candidate {
        var index: Int
        var visible: Rect
        var size: Double { visible.size.width * visible.size.height }
    }

    static func choose(
        in snapshot: AccessibilitySnapshot,
        surroundings: PointerSurroundings,
        lastClick: Point?,
        keeping: ScrollAnchor?,
        requireStablePanel: Bool = false
    ) -> ScrollChoice? {
        let elements = snapshot.elements
        var indexes = [ElementID: Int](minimumCapacity: elements.count)
        var window: Int?
        var sheet: Int?
        var areas: [Int] = []
        for index in elements.indices {
            let id = elements[index].id
            indexes[id] = index
            let rawRole = elements[index].rawRole
            if areaRawRoles.contains(rawRole) { areas.append(index) }
            if rawRole == "AXWindow", window == nil { window = index }
            // The last one read is the one on top.
            if rawRole == "AXSheet", elements[index].frame != nil { sheet = index }
        }

        /// The element and what holds it, nearest first. Bounded, so a broken parent chain cannot loop.
        func chain(_ start: Int) -> [Int] {
            var result = [start]
            var current = start
            while result.count <= 80, let parent = elements[current].parent, let next = indexes[parent] {
                result.append(next)
                current = next
            }
            return result
        }

        // A dialog that is not a sheet (a page's own) rules only when it holds the keyboard focus, as a modal one
        // does: a cookie notice or a chat bubble marked as a dialog must not take the scroll from the page.
        if sheet == nil, let id = snapshot.focusedElement, let focused = indexes[id] {
            sheet = chain(focused).first {
                elements[$0].frame != nil && elements[$0].subrole.map(modalSubroles.contains) == true
            }
        }

        /// The front surface: the sheet or dialog when there is one, else the window.
        let front = sheet ?? window

        func visiblePart(_ frame: Rect) -> Rect? {
            if surroundings.screens.isEmpty { return frame }
            var best: Rect?
            for screen in surroundings.screens {
                guard let part = frame.intersection(screen) else { continue }
                if part.size.width * part.size.height > (best.map { $0.size.width * $0.size.height } ?? 0) {
                    best = part
                }
            }
            return best
        }

        let frontVisible = front.flatMap { elements[$0].frame }.flatMap(visiblePart)

        /// Nil when `index` is not an area to scroll: a one-line text, something in a bar, behind the sheet, or
        /// with nothing of it on screen.
        func candidate(_ index: Int) -> Candidate? {
            guard var rect = elements[index].frame else { return nil }
            if elements[index].rawRole == "AXTextArea", rect.size.height < longTextHeight { return nil }
            let holders = chain(index)
            if let sheet, !holders.contains(sheet) { return nil }
            for holder in holders.dropFirst() {
                let rawRole = elements[holder].rawRole
                if rawRole == "AXToolbar" { return nil }
                // A tab strip is a bar; a tab group around a whole pane is not.
                if rawRole == "AXTabGroup", (elements[holder].frame?.size.height ?? .infinity) < longTextHeight {
                    return nil
                }
                // A document is as tall as all of it: what shows is what its scroll areas let through.
                if areaRawRoles.contains(rawRole), let outer = elements[holder].frame {
                    guard let clipped = rect.intersection(outer) else { return nil }
                    rect = clipped
                }
            }
            if let frontFrame = front.flatMap({ elements[$0].frame }) {
                guard let clipped = rect.intersection(frontFrame) else { return nil }
                rect = clipped
            }
            guard let visible = visiblePart(rect), visible.size.width >= 1, visible.size.height >= 1 else {
                return nil
            }
            return Candidate(index: index, visible: visible)
        }

        let candidates = areas.compactMap(candidate)
        /// The first of the largest: of a scroll area and the document filling it, the scroll area.
        var largest: Candidate?
        for next in candidates where next.size > (largest?.size ?? 0) * 1.001 {
            largest = next
        }

        let strict = keeping?.boundWindow != nil || keeping?.stableID != nil
        func kept() -> Candidate? {
            guard let keeping else { return nil }
            if strict {
                guard let window = keeping.boundWindow, let id = keeping.stableID,
                      snapshot.windowCaptureIdentity == window, snapshot.app.pid == window.pid,
                      window.token != 0,
                      elements.lazy.filter({ $0.id == id }).prefix(2).count == 1 else { return nil }
                let matches = candidates.filter { found in
                    let element = elements[found.index]
                    return element.id == id && element.isEnabled && element.app?.pid == window.pid
                        && element.rawRole == keeping.rawRole && element.title == keeping.title
                        && element.label == keeping.label && isSamePlace(found.visible, keeping.visible)
                }
                // A window-only or sheet-only fallback was never an independently
                // identifiable panel; it cannot sustain continued protected scrolling.
                return matches.count == 1 ? matches.first : nil
            }
            return candidates.first { found in
                let element = elements[found.index]
                return element.rawRole == keeping.rawRole && element.title == keeping.title
                    && element.label == keeping.label && element.app?.pid == keeping.pid
                    && isSamePlace(found.visible, keeping.visible)
            }
        }

        func focusedArea() -> Candidate? {
            guard let id = snapshot.focusedElement, let focused = indexes[id] else { return nil }
            let holders = chain(focused)
            for (step, holder) in holders.enumerated() {
                guard var found = candidates.first(where: { $0.index == holder }) else { continue }
                // Of a scroll area and the document or list filling it, the scroll area, as among the largest.
                for outer in holders.dropFirst(step + 1) {
                    guard let next = candidates.first(where: { $0.index == outer }),
                          isSamePlace(next.visible, found.visible) else { break }
                    found = next
                }
                guard let frontVisible else { return found }
                let narrow = found.visible.size.width < frontVisible.size.width * narrowShare
                let share = found.size / max(1, frontVisible.size.width * frontVisible.size.height)
                if !narrow, share >= reasonableShare { return found }
                // Chosen by the person: the last click, or the pointer resting on it.
                if [lastClick, surroundings.pointer].contains(where: { $0.map(found.visible.contains) == true }) {
                    return found
                }
                // The only one: every other area is this same place.
                if candidates.allSatisfy({ isSamePlace($0.visible, found.visible) }) { return found }
            }
            return nil
        }

        let chosen: Candidate
        if strict {
            guard let found = kept() else { return nil }
            chosen = found
        } else if let found = kept() ?? focusedArea() ?? largest {
            chosen = found
        } else if let front, let frontVisible {
            chosen = Candidate(index: front, visible: frontVisible)
        } else {
            return nil
        }
        let strictPlacement = strict || requireStablePanel
        if strictPlacement {
            let area = elements[chosen.index]
            guard let window = snapshot.windowCaptureIdentity, window.token != 0,
                  snapshot.app.pid == window.pid, area.app?.pid == window.pid,
                  area.isEnabled, areaRawRoles.contains(area.rawRole),
                  elements.lazy.filter({ $0.id == area.id }).prefix(2).count == 1 else { return nil }
        }
        // An overlapping sibling panel can claim the wheel even if it fills the
        // old area. Only content actually belonging to the kept panel can be
        // treated as its own large document/list for this placement rule.
        let content = strictPlacement ? Set(elements.indices.filter {
            $0 != chosen.index && ["AXWebArea", "AXTable", "AXList", "AXOutline"].contains(elements[$0].rawRole)
                && chain($0).contains(chosen.index)
        }) : []
        guard let wheelPoint = point(in: chosen.visible, of: Set(chain(chosen.index)), elements: elements,
                                     pointer: surroundings.pointer, strict: strictPlacement, content: content) else { return nil }
        return ScrollChoice(area: elements[chosen.index], visible: chosen.visible, point: wheelPoint,
                            boundWindow: snapshot.windowCaptureIdentity)
    }

    /// Conservative, local movement evidence for repeating a protected vertical
    /// scroll: the same retained panel and at least one stable descendant moved
    /// as expected. Unrelated windows, value/text changes and pixels never count.
    /// This is a deny-only heuristic, not a certificate of a scroll's causality.
    static func observedVerticalMovement(_ anchor: ScrollAnchor, before: AccessibilitySnapshot,
                                         after: AccessibilitySnapshot, dy: Double) -> Bool {
        guard let window = anchor.boundWindow, let panelID = anchor.stableID,
              before.windowCaptureIdentity == window, after.windowCaptureIdentity == window,
              before.app.pid == window.pid, after.app.pid == window.pid,
              after.capturedAt > before.capturedAt, dy.isFinite, dy != 0,
              !before.truncated, !after.truncated else { return false }
        func indexed(_ snapshot: AccessibilitySnapshot) -> [ElementID: ScreenElement]? {
            var result: [ElementID: ScreenElement] = [:]
            for item in snapshot.elements {
                guard result[item.id] == nil else { return nil }
                result[item.id] = item
            }
            return result
        }
        guard let old = indexed(before), let new = indexed(after),
              let firstPanel = old[panelID], let nextPanel = new[panelID],
              firstPanel.app?.pid == window.pid, nextPanel.app?.pid == window.pid,
              nextPanel.rawRole == anchor.rawRole, firstPanel.rawRole == anchor.rawRole,
              firstPanel.title == anchor.title, nextPanel.title == anchor.title,
              firstPanel.label == anchor.label, nextPanel.label == anchor.label,
              firstPanel.isEnabled, nextPanel.isEnabled,
              firstPanel.frame == nextPanel.frame else { return false }
        func belongs(_ item: ScreenElement, to items: [ElementID: ScreenElement]) -> Bool {
            var seen: Set<ElementID> = [item.id]
            var parent = item.parent
            while let id = parent, seen.count < 81 {
                guard seen.insert(id).inserted, let ancestor = items[id], ancestor.app?.pid == window.pid else { return false }
                if id == panelID { return true }
                // A nested scrollable panel can move independently of the approved one.
                if ancestor.rawRole == "AXScrollArea" { return false }
                parent = ancestor.parent
            }
            return false
        }
        var matchedMovement = false
        for (id, prior) in old where id != panelID {
            guard let next = new[id], prior.rawRole == next.rawRole,
                  prior.title == next.title, prior.label == next.label,
                  prior.app?.pid == window.pid, next.app?.pid == window.pid,
                  let a = prior.frame, let b = next.frame,
                  a.intersection(anchor.visible) != nil || b.intersection(anchor.visible) != nil,
                  a.size == b.size, abs(a.minX - b.minX) <= 1,
                  belongs(prior, to: old), belongs(next, to: new) else { continue }
            let movement = b.minY - a.minY
            // Scroll up moves the displayed content down; scroll down moves it up.
            if movement.isFinite && abs(movement) > 1 {
                guard (movement > 0) == (dy > 0) else { return false }
                matchedMovement = true
            }
        }
        return matchedMovement
    }

    /// This is GEOMETRIC containment only (no claim about occlusion). It does not
    /// authorize scrolling or infer a destination in an ordinary scroll command.
    /// Useful to refuse implicit "scroll until the click becomes possible" in a
    /// protected window before any attempt to move an unrelated panel.
    enum ScopedRevealVisibility: String { case alreadyInsideViewport, outsideViewport, unavailable }

    static func scopedRevealVisibility(of id: ElementID, in snapshot: AccessibilitySnapshot) -> ScopedRevealVisibility {
        guard let window = snapshot.windowCaptureIdentity, window.token != 0, snapshot.app.pid == window.pid else { return .unavailable }
        func usable(_ r: Rect) -> Bool {
            r.minX.isFinite && r.maxX.isFinite && r.minY.isFinite && r.maxY.isFinite
                && r.size.width > 0 && r.size.height > 0
        }
        guard usable(window.frame) else { return .unavailable }
        var unique: [ElementID: ScreenElement] = [:]
        for element in snapshot.elements {
            guard unique[element.id] == nil else { return .unavailable }
            unique[element.id] = element
        }
        guard let target = unique[id], target.app?.pid == window.pid, let frame = target.frame,
              usable(frame) else { return .unavailable }
        var viewport: Rect? = window.frame
        var sawPanel = false, reachedRoot = false
        var seen: Set<ElementID> = [id]
        var ancestorID = target.parent
        while let currentID = ancestorID, seen.count < 81 {
            guard seen.insert(currentID).inserted, let ancestor = unique[currentID],
                  ancestor.app?.pid == window.pid else { return .unavailable }
            if areaRawRoles.contains(ancestor.rawRole) {
                guard let bounds = ancestor.frame, usable(bounds) else { return .unavailable }
                sawPanel = true
                viewport = viewport.flatMap { $0.intersection(bounds) }
            }
            if ancestor.rawRole == "AXWindow" {
                guard ancestor.frame == window.frame else { return .unavailable }
                reachedRoot = true
                break
            }
            ancestorID = ancestor.parent
        }
        guard sawPanel && reachedRoot else { return .unavailable }
        guard let viewport else { return .outsideViewport }
        return frame.minX >= viewport.minX && frame.minY >= viewport.minY
            && frame.maxX <= viewport.maxX && frame.maxY <= viewport.maxY ? .alreadyInsideViewport : .outsideViewport
    }

    private static func distance(_ offset: Point) -> Double { offset.x * offset.x + offset.y * offset.y }

    private static func isSamePlace(_ one: Rect, _ other: Rect) -> Bool {
        abs(one.center.x - other.center.x) <= 48 && abs(one.center.y - other.center.y) <= 48
            && abs(one.size.width - other.size.width) <= other.size.width / 4
            && abs(one.size.height - other.size.height) <= other.size.height / 4
    }

    /// The pointer where it already is, when that is a good place; else the free place nearest the middle.
    private static func point(
        in visible: Rect, of holders: Set<Int>, elements: [ScreenElement], pointer: Point?,
        strict: Bool, content: Set<Int>
    ) -> Point? {
        let size = visible.size.width * visible.size.height
        var obstacles: [Rect] = []
        for index in elements.indices where !holders.contains(index) {
            // Only what takes the wheel for itself; a field or a slider always, another area only when it is
            // smaller than the chosen one (the document filling it is the area itself).
            let always: Bool
            switch elements[index].rawRole {
            case "AXTextField", "AXSecureTextField", "AXSearchField", "AXComboBox", "AXSlider", "AXIncrementor",
                 "AXMap", "AXToolbar":
                always = true
            case "AXScrollArea", "AXWebArea", "AXTable", "AXOutline", "AXList", "AXTextArea":
                always = false
            default:
                continue
            }
            guard let frame = elements[index].frame, let part = frame.intersection(visible),
                  always || part.size.width * part.size.height < size * 0.9
                    || (strict && !content.contains(index)) else { continue }
            obstacles.append(part)
        }
        func isFree(_ point: Point) -> Bool { !obstacles.contains { $0.contains(point) } }

        if let pointer, visible.contains(pointer), isFree(pointer) { return pointer }
        let middle = visible.center
        if isFree(middle) { return middle }
        // Tenths of the area, nearest the middle first.
        let steps = [0.0, -0.1, 0.1, -0.2, 0.2, -0.3, 0.3, -0.4, 0.4, -0.45, 0.45]
        var offsets: [Point] = []
        for x in steps {
            for y in steps { offsets.append(Point(x: x, y: y)) }
        }
        offsets.sort { distance($0) < distance($1) }
        for offset in offsets {
            let next = Point(
                x: middle.x + offset.x * visible.size.width, y: middle.y + offset.y * visible.size.height
            )
            if isFree(next) { return next }
        }
        return strict ? nil : middle
    }
}
