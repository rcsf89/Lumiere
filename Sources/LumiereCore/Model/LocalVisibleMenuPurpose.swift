import Foundation

/// In-memory distinction between accepting a menu command and proving its
/// downstream effect. Intentionally not Codable. Package access lets only the
/// trusted executable reuse it; actual action authorization is still required.
package struct LocalVisibleMenuPurpose: Hashable, Sendable {
    package struct Subject: Hashable, Sendable {
        package let id: ElementID
        package let parentID: ElementID
        package let pid: Int32
        package let frame: Rect
        package let subrole: String?
        package let titleUnits: [UInt16]
        package let helpUnits: [UInt16]

        package init?(_ element: ScreenElement) {
            guard element.role == .menuItem, element.rawRole == "AXMenuItem", element.isEnabled,
                  (element.label ?? "").isEmpty, (element.placeholder ?? "").isEmpty,
                  element.subrole == nil || element.subrole == "AXApplicationDialog",
                  !KnownApplications.isPasswordManager(element.app?.bundleID, name: element.app?.name ?? ""),
                  !UnverifiedUndoPolicy.isHistoryControl(element),
                  let idParent = element.parent, idParent != element.id,
                  LocalVisibleMenuPurpose.validID(idParent), LocalVisibleMenuPurpose.validID(element.id),
                  let pid = element.app?.pid, pid > 0,
                  let frame = element.frame, frame.size.width > 0, frame.size.height > 0,
                  [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite),
                  let title = element.title, title.utf16.count <= 4_096,
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !title.utf16.contains(0), (element.help ?? "").utf16.count <= 4_096,
                  !(element.help ?? "").utf16.contains(0) else { return nil }
            id = element.id; parentID = idParent; self.pid = pid
            self.frame = frame; subrole = element.subrole
            titleUnits = Array(title.utf16); helpUnits = Array((element.help ?? "").utf16)
        }

        /// Minimal native identity. No contents, values, URL, children, bundle
        /// metadata or references to a complete screen ever travel with it.
        package func nativeParent() -> ScreenElement {
            ScreenElement(id: id, role: .menuItem, rawRole: "AXMenuItem", subrole: subrole,
                title: String(decoding: titleUnits, as: UTF16.self),
                help: helpUnits.isEmpty ? nil : String(decoding: helpUnits, as: UTF16.self), frame: frame,
                parent: parentID, app: AppRef(name: "", pid: pid))
        }
    }

    package enum Goal: Hashable, Sendable {
        case enterFullScreen, exitFullScreen

        /// The existing screen resolver vocabulary, with no new commands.
        package var menuTitles: [String] {
            self == .enterFullScreen
                ? ["Enter Full Screen", "Entrar em Tela Cheia", "Usar Tela Cheia",
                   "Entrar em ecrã inteiro", "Entrar em ecrã completo", "Entrar no modo de ecrã inteiro"]
                : ["Exit Full Screen", "Sair da Tela Cheia", "Sair do Modo Tela Cheia",
                   "Sair do ecrã inteiro", "Sair do ecrã completo", "Sair do modo de ecrã inteiro"]
        }

        /// Only a recognized keyboard hint is ignored. A parenthesized
        /// purchase/delete/account qualifier is meaning, not decoration.
        package func owns(title: String) -> Bool {
            let locale = Locale(identifier: "en_US_POSIX")
            func normalized(_ s: String) -> String {
                ShortcutHint.removed(from: s).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    locale: locale).lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            let candidate = normalized(title)
            return menuTitles.contains { normalized($0) == candidate }
        }
    }
    /// In-memory replay brake only. Mutating its phase does not change the
    /// enclosing step's hash/equality, and copies share the same lock.
    private final class Once: @unchecked Sendable, Hashable {
        let step: UUID
        private let lock = NSLock()
        private var phase = 0
        init(_ step: UUID) { self.step = step }
        func advance(from expected: Int) -> Bool {
            lock.withLock {
                guard phase == expected else { return false }
                phase += 1
                return true
            }
        }
        static func == (lhs: Once, rhs: Once) -> Bool { lhs.step == rhs.step }
        func hash(into hasher: inout Hasher) { hasher.combine(step) }
    }
    private let once: Once
    package let stepID: UUID
    package let goal: Goal
    package let target: Subject
    package let topMenu: Subject
    package let root: ElementID
    package let window: WindowCaptureIdentity
    package let generation: UInt64

    private static func validID(_ id: ElementID) -> Bool {
        !id.rawValue.isEmpty && id.rawValue.utf8.count <= 4_096 && !id.rawValue.utf8.contains(0)
    }

    /// The post-gate executor and the bound native adapter each have one
    /// distinct entry. This state can refuse a replay; it never replaces
    /// the host, original window, typed lease, target or confirmation.
    package func beginExecutor(step id: UUID) -> Bool { id == stepID && once.advance(from: 0) }
    package func enterAdapter() -> Bool { once.advance(from: 1) }

    package init?(stepID: UUID, goal: Goal, target: Subject, topMenu: Subject, root: ElementID,
                  window: WindowCaptureIdentity, generation: UInt64) {
        guard goal.owns(title: String(decoding: target.titleUnits, as: UTF16.self)),
              generation != 0, window.token != 0, window.pid == target.pid, target.pid == topMenu.pid,
              Self.validID(root), root != target.id, root != topMenu.id, target.id != topMenu.id,
              window.frame.size.width > 0, window.frame.size.height > 0,
              [window.frame.minX,window.frame.minY,window.frame.maxX,window.frame.maxY].allSatisfy(\.isFinite),
              window.frame.contains(target.frame.center), window.frame.contains(topMenu.frame.center) else { return nil }
        self.stepID = stepID; self.once = Once(stepID)
        self.goal = goal; self.target = target; self.topMenu = topMenu
        self.root = root; self.window = window; self.generation = generation
    }
}
