import Foundation
import LumiereCore

/// A display-only result. No command, action, handle or continuation can be executed from this type.
public struct WindowsTypedPlanPreview: Equatable, Sendable {
    enum Step: Equatable, Sendable { case unsupported, scrollUp, scrollDown, tab, openNamedApp(String) }
    let step: Step
    private init(_ step: Step) { self.step = step }

    // Bound the *known* raw language before the more permissive fast-path matcher. Never call it
    // with an unreviewed string, target resolver, snapshot, literal, history or provider.
    public static func parse(_ raw: String) -> Self? {
        let start = raw.unicodeScalars.drop(while: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) ||
                $0.properties.generalCategory == .format
        })
        guard let first = start.first, first == "/" || first == "／" else { return nil }
        let head = String(String.UnicodeScalarView(start.prefix(32))).lowercased()
        func marker(_ s: String) -> String? {
            for word in ["/plano", "/plan"] where s.hasPrefix(word) {
                if let c = s.dropFirst(word.count).unicodeScalars.first, CharacterSet.alphanumerics.contains(c) { continue }
                return word
            }
            return nil
        }
        guard let prefix = marker(head) else {
            // Reserve a malformed spelling/separator locally; never fix it up into an execution.
            let scalars = start.dropFirst().drop(while: {
                CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
            }).lazy.filter { !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format }.prefix(16)
            return marker("/" + String(String.UnicodeScalarView(scalars)).lowercased()) == nil ? nil : .init(.unsupported)
        }
        guard raw.utf8.count <= 256, !raw.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format ||
                (CharacterSet.whitespacesAndNewlines.contains($0) && $0.value != 32)
        }) else { return .init(.unsupported) }
        let suffix = String(String.UnicodeScalarView(start)).dropFirst(prefix.count)
        guard suffix.first == " " else { return .init(.unsupported) }
        let body = String(suffix).trimmingCharacters(in: .whitespaces)
        let words = body.split(separator: " ").map(String.init)
        let key = words.joined(separator: " ").precomposedStringWithCanonicalMapping.lowercased()
        let expected: Step
        let expectedApp: String?
        switch key {
        case "sobe", "sobe a página", "scroll up": expected = .scrollUp; expectedApp = nil
        case "desce", "desce a página", "scroll down": expected = .scrollDown; expectedApp = nil
        case "pressiona tab", "press tab": expected = .tab; expectedApp = nil
        default:
            guard let verb = words.first?.lowercased(), ["open", "abre", "abrir"].contains(verb) else { return .init(.unsupported) }
            let target = words.dropFirst().joined(separator: " ")
            let names = ["chrome": "Google Chrome", "google chrome": "Google Chrome", "word": "Microsoft Word",
                         "microsoft word": "Microsoft Word", "excel": "Microsoft Excel", "microsoft excel": "Microsoft Excel",
                         "spotify": "Spotify"]
            guard let canonical = names[target.lowercased()] else { return .init(.unsupported) }
            expectedApp = canonical
            expected = .openNamedApp(target) // only the short, allowlisted product name actually typed
        }
        let grammar = CommandGrammar()
        guard case let .local(steps) = grammar.parse(normalized: TextNormalizer.normalize(key),
                originalRemainder: nil, snapshot: nil, lastActionLine: nil), steps.count == 1, let one = steps.first
        else { return .init(.unsupported) }
        switch (expected, one) {
        case (.scrollUp, .scroll(.focused, 0, let dy)) where dy > 0: return .init(.scrollUp)
        case (.scrollDown, .scroll(.focused, 0, let dy)) where dy < 0: return .init(.scrollDown)
        case (.tab, .press(let key)) where key.key == "tab" && key.modifiers.isEmpty: return .init(.tab)
        case (.openNamedApp, .openApplication(let name)) where name == expectedApp: return .init(expected)
        default: return .init(.unsupported)
        }
    }

    /// Native callback enters the read-only admission synchronously. The only injected operations
    /// are a check of an *existing* session and a ticketed, display-only callback. Nothing can
    /// create a real session here. The returned task is a test seam, not an execution token.
    @discardableResult
    public func presentIfIdle(ticket: UInt64, gate: WindowsTrainingAdmission, language: InterfaceLanguage,
                              existingIsIdle: @escaping @Sendable () async -> Bool,
                              display: @escaping @Sendable (String, UInt64) -> Void) -> Task<Void, Never>? {
        guard ticket != 0 else { return nil }
        switch gate.beginLocalTextCheck() {
        case .busy, .alreadyPending:
            display(Self.busyMessage(language: language), ticket)
        case .check(let check):
            return Task {
                let idle = await existingIsIdle()
                let panel = message(language: language), busy = Self.busyMessage(language: language)
                gate.finishTrainingCheck(check, sessionIdle: idle) { presentation in
                    guard !Task.isCancelled else { return }
                    display(presentation == .preview ? panel : busy, ticket)
                }
            }
        case .closed, .unavailable:
            break
        }
        return nil
    }

    public static func busyMessage(language: InterfaceLanguage) -> String {
        switch language {
        case .portuguese: "Simulação indisponível durante o pedido atual. Nada foi executado pela simulação."
        case .english: "Preview unavailable during the current request. The preview executed nothing."
        case .spanish: "Simulación no disponible durante la solicitud actual. La simulación no ha ejecutado nada."
        case .french: "Simulation indisponible pendant la demande en cours. La simulation n’a rien exécuté."
        case .german: "Vorschau während der laufenden Anfrage nicht verfügbar. Die Vorschau hat nichts ausgeführt."
        case .japanese: "依頼の処理中はプレビューできません。プレビューでは何も実行していません。"
        case .chinese: "处理当前请求时无法预览。预览未执行任何操作。"
        }
    }

    /// The UI can only display this text; it cannot extract a runnable plan or accept an approval.
    public func message(language: InterfaceLanguage) -> String {
        typealias Copy = (title: String, unsupported: String, up: String, down: String, tab: String, app: String, end: String)
        let copy: Copy = switch language {
        case .portuguese: ("Simulação local", "Pedido não suportado. Experimenta /plano desce a página.", "Deslocaria a página para cima.", "Deslocaria a página para baixo.", "Premiria a tecla Tab.", "Tentaria abrir", "Nada foi executado.")
        case .english: ("Local preview", "Unsupported request. Try /plan scroll down.", "Would scroll up.", "Would scroll down.", "Would press Tab.", "Would try to open", "Nothing was executed.")
        case .spanish: ("Simulación local", "Solicitud no admitida. Prueba /plan scroll down.", "Desplazaría la página hacia arriba.", "Desplazaría la página hacia abajo.", "Pulsaría la tecla Tab.", "Intentaría abrir", "No se ha ejecutado nada.")
        case .french: ("Simulation locale", "Demande non prise en charge. Essayez /plan scroll down.", "Ferait défiler la page vers le haut.", "Ferait défiler la page vers le bas.", "Appuierait sur la touche Tab.", "Tenterait d’ouvrir", "Rien n’a été exécuté.")
        case .german: ("Lokale Vorschau", "Nicht unterstützte Anfrage. Probiere /plan scroll down.", "Würde nach oben scrollen.", "Würde nach unten scrollen.", "Würde die Tabulatortaste drücken.", "Würde versuchen, diese App zu öffnen:", "Es wurde nichts ausgeführt.")
        case .japanese: ("ローカルプレビュー", "この依頼は対象外です。例: /plan scroll down", "上にスクロールする想定です。", "下にスクロールする想定です。", "Tab キーを押す想定です。", "実行した場合に起動を試みるアプリ:", "何も実行していません。")
        case .chinese: ("本地预览", "不支持该请求。示例：/plan scroll down", "如果执行，将向上滚动。", "如果执行，将向下滚动。", "如果执行，将按 Tab 键。", "如果执行，将尝试打开：", "未执行任何操作。")
        }
        let body: String = switch step {
        case .unsupported: copy.unsupported
        case .scrollUp: copy.up
        case .scrollDown: copy.down
        case .tab: copy.tab
        case .openNamedApp(let typedName): copy.app + " " + typedName
        }
        return copy.title + "\n" + body + "\n" + copy.end
    }
}
