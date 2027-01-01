import Foundation
import LumiereCore
import LumiereRuntime

/// GUI-only typed diagnostic. The parser is never part of voice or model grammar.
public enum WindowsLatencyCommand: Equatable, Sendable {
    case invalid
    case control(SessionLatencyControl)

    private static let markers = ["/latência", "/latencia", "/latency"]

    static func badScalar(_ s: Unicode.Scalar) -> Bool {
        CharacterSet.controlCharacters.contains(s) || s.properties.generalCategory == .format ||
            (CharacterSet.whitespacesAndNewlines.contains(s) && s.value != 32)
    }

    private static func marker(_ s: String) -> String? {
        markers.first { word in
            guard s.hasPrefix(word) else { return false }
            guard let next = s.dropFirst(word.count).unicodeScalars.first else { return true }
            return !CharacterSet.alphanumerics.contains(next)
        }
    }

    public static func parse(_ raw: String) -> Self? {
        // Do not transform ordinary text on its way to the usual parser.
        let start = raw.unicodeScalars.drop(while: { CharacterSet.whitespacesAndNewlines.contains($0) || badScalar($0) })
        guard let first = start.first, first == "/" || first == "／" else { return nil }
        let head = String(String.UnicodeScalarView(start.prefix(32))).precomposedStringWithCanonicalMapping.lowercased()
        guard let prefix = marker(head) else {
            // Reserve malformed spellings of a known marker, not unrelated words.
            let scalars = start.dropFirst().drop(while: { CharacterSet.whitespacesAndNewlines.contains($0) || badScalar($0) })
                .lazy.filter { !badScalar($0) }.prefix(24)
            let candidate = "/" + String(String.UnicodeScalarView(scalars)).precomposedStringWithCanonicalMapping.lowercased()
            return marker(candidate) == nil ? nil : .invalid
        }
        guard raw.utf8.count <= 100, !raw.unicodeScalars.contains(where: badScalar) else { return .invalid }
        let text = String(String.UnicodeScalarView(start)).precomposedStringWithCanonicalMapping.lowercased()
        let suffix = text.dropFirst(prefix.count)
        guard suffix.first == " " else { return .invalid }
        switch suffix.trimmingCharacters(in: .whitespaces) {
        case "iniciar", "start": return .control(.start)
        case "mostrar", "show": return .control(.show)
        case "parar", "stop": return .control(.stop)
        default: return .invalid
        }
    }

    public func message(_ result: SessionLatencyControlResult, language: InterfaceLanguage,
                        native: WindowsCompositorLatency? = nil, includeNative: Bool = false) -> String {
        let copy = Copy.forLanguage(language)
        if self == .invalid { return copy.help }
        switch result {
        case .unavailable: return copy.unavailable
        case .started: return copy.started
        case .disabled: return copy.disabled
        case .stopped: return copy.stopped
        case .report(let snapshot):
            let unknown = "—"
            var lines = [copy.title, "\(copy.turns): \(snapshot.retainedTurns)/\(snapshot.capacity).", copy.legend]
            func format(_ value: Double?) -> String {
                guard let value, value.isFinite, value >= 0 else { return unknown }
                if value > 0 && value < 0.001 { return "<0.001" }
                return String(format: "%.3f", value)
            }
            for (metric, label) in zip(SessionLatencyMetric.allCases, copy.labels) {
                guard let item = snapshot.metrics[metric.rawValue] else {
                    lines.append("\(label): \(unknown)")
                    continue
                }
                lines.append("\(label): \(item.observed)/\(item.notObserved)")
                lines.append("p50 \(format(item.p50Milliseconds)) ms · p95 \(format(item.p95Milliseconds)) ms")
            }
            lines.append(copy.scope)
            if includeNative {
                lines.append("")
                let nativeText = NativeCopy.forLanguage(language)
                lines.append(nativeText.title)
                if let native, native.enabled {
                    lines.append(nativeText.attempts + ": " + String(native.retained) + "/128.")
                    lines.append(copy.legend + ": " + String(native.observed) + "/" + String(native.notObserved))
                    lines.append("p50 " + format(native.p50Ms) + " ms · p95 " + format(native.p95Ms) + " ms")
                    lines.append(nativeText.scope)
                } else {
                    lines.append(nativeText.unavailable)
                }
            }
            return lines.joined(separator: "\n")
        }
    }

    private struct NativeCopy {
        let title, attempts, scope, unavailable: String
        static func forLanguage(_ language: InterfaceLanguage) -> Self {
            switch language {
            case .portuguese:
                .init(title: "Envio nativo → entrega bem-sucedida ao compositor",
                      attempts: "Tentativas de primeira apresentação retidas",
                      scope: "Primeiro envio admitido por pedido gerido. Inclui fila e desenho até ao retorno de UpdateLayeredWindow; não mede quando a imagem fica visível no monitor.",
                      unavailable: "Medição nativa desligada ou indisponível. Usa /latencia iniciar quando a sessão estiver inativa.")
            case .english:
                .init(title: "Native submission → successful compositor submission",
                      attempts: "Retained first-presentation attempts",
                      scope: "First admitted submission per managed request. Includes queue and rendering until UpdateLayeredWindow returns; not monitor paint.",
                      unavailable: "Native measurement is off or unavailable. Use /latency start when the session is idle.")
            case .spanish:
                .init(title: "Envío nativo → entrega correcta al compositor",
                      attempts: "Intentos conservados de primera presentación",
                      scope: "Primer envío admitido por solicitud gestionada. Incluye la cola y el dibujo hasta el retorno de UpdateLayeredWindow; no mide el monitor.",
                      unavailable: "Medición nativa desactivada o no disponible. Usa /latency start con la sesión inactiva.")
            case .french:
                .init(title: "Envoi natif → transmission réussie au compositeur",
                      attempts: "Tentatives de premier affichage conservées",
                      scope: "Premier envoi admis par demande gérée. Inclut la file et le rendu jusqu’au retour de UpdateLayeredWindow ; pas l’affichage du moniteur.",
                      unavailable: "Mesure native désactivée ou indisponible. Utilisez /latency start lorsque la session est inactive.")
            case .german:
                .init(title: "Native Übergabe → erfolgreiche Compositor-Übergabe",
                      attempts: "Gespeicherte erste Anzeigeversuche",
                      scope: "Erste zugelassene Übergabe je verwalteter Anfrage. Umfasst Warteschlange und Rendering bis zur Rückkehr von UpdateLayeredWindow, nicht die Monitorausgabe.",
                      unavailable: "Native Messung aus oder nicht verfügbar. Verwende /latency start bei inaktiver Sitzung.")
            case .japanese:
                .init(title: "ネイティブ送信 → コンポジターへの送信成功",
                      attempts: "保持した初回表示の試行数",
                      scope: "管理対象の依頼ごとに受理された最初の表示要求です。UpdateLayeredWindow が戻るまでの待ち行列と描画を含み、モニター表示は測定しません。",
                      unavailable: "ネイティブ測定は無効または利用不可です。セッションが待機中に /latency start を使用してください。")
            case .chinese:
                .init(title: "本机提交 → 成功提交到合成器",
                      attempts: "保留的首次显示尝试次数",
                      scope: "每个受管理请求的首个已受理显示请求。包括队列与绘制，直到 UpdateLayeredWindow 返回；不测量显示器画面。",
                      unavailable: "本机测量已关闭或不可用。请在会话空闲时使用 /latency start。")
            }
        }
    }

    private struct Copy {
        let title, help, unavailable, started, disabled, stopped, turns, legend: String
        let labels: [String]
        let scope: String
        static func forLanguage(_ l: InterfaceLanguage) -> Self {
            switch l {
            case .portuguese:
                .init(title: "Latência local (em memória)", help: "Escreve /latencia iniciar, /latencia mostrar ou /latencia parar.",
                      unavailable: "Latência indisponível. É necessária uma sessão existente e inativa. Nada foi alterado.",
                      started: "Diagnóstico de latência iniciado. As amostras anteriores foram limpas.",
                      disabled: "Diagnóstico desligado. Usa /latencia iniciar.", stopped: "Diagnóstico desligado; amostras eliminadas.",
                      turns: "Pedidos retidos", legend: "Observados / não observados · — = sem amostra",
                      labels: ["Entrada → imagem no router", "Entrada → decisão do router", "Entrada → primeiro excerto parcial do modelo", "Entrada → envio ao painel",
                               "Entrada → entrega à execução", "Entrada → efeito local confirmado", "Parar → revogação do turno"],
                      scope: "Entrada = admissão do turno no coordenador; Parar = início do tratamento da interrupção até à revogação. Excerto = primeira pré-visualização de resposta aceite pelo planeador no turno, mesmo de um rascunho já preparado. Respostas locais ou sem pré-visualização ficam sem amostra. Não mede a apresentação no ecrã, o primeiro token nem isola a latência do modelo; não compara aplicações.")
            case .english:
                .init(title: "Local latency (in memory)", help: "Type /latency start, /latency show or /latency stop.",
                      unavailable: "Latency unavailable. An existing idle session is required. Nothing changed.",
                      started: "Latency diagnostics started. Earlier samples were cleared.",
                      disabled: "Diagnostics are off. Use /latency start.", stopped: "Diagnostics off; samples cleared.",
                      turns: "Retained requests", legend: "Observed / not observed · — = no sample",
                      labels: ["Input → image at router", "Input → router decision", "Input → first planner response preview", "Input → panel submission",
                               "Input → executor handoff", "Input → confirmed local effect", "Stop → turn revocation"],
                      scope: "Input starts at coordinator turn admission; Stop measures interrupt entry to generation revocation. Preview = first accepted incremental planner reply for the turn, including an adopted draft. Local or no-preview replies have no sample. Does not measure screen paint, model first-token time or isolated model latency; not an app comparison.")
            case .spanish:
                .init(title: "Latencia local (en memoria)", help: "Escribe /latency start, /latency show o /latency stop.",
                      unavailable: "Latencia no disponible. Se requiere una sesión existente e inactiva. No se ha cambiado nada.",
                      started: "Diagnóstico de latencia iniciado. Se han borrado las muestras anteriores.",
                      disabled: "Diagnóstico desactivado. Usa /latency start.", stopped: "Diagnóstico desactivado; muestras borradas.",
                      turns: "Solicitudes conservadas", legend: "Observadas / no observadas · — = sin muestra",
                      labels: ["Entrada → imagen en el enrutador", "Entrada → decisión del enrutador", "Entrada → primer fragmento parcial del modelo", "Entrada → envío al panel",
                               "Entrada → entrega al ejecutor", "Entrada → efecto local confirmado", "Parar → revocación del turno"],
                      scope: "La entrada se mide desde la admisión del turno en el coordinador; Parar, desde el inicio de la interrupción hasta la revocación del turno. Fragmento = primera vista previa de la respuesta del planificador aceptada en el turno, incluso de un borrador adoptado. Las respuestas locales o sin vista previa no tienen muestra. No mide la presentación en pantalla, el primer token ni aísla la latencia del modelo; no compara aplicaciones.")
            case .french:
                .init(title: "Latence locale (en mémoire)", help: "Saisissez /latency start, /latency show ou /latency stop.",
                      unavailable: "Latence indisponible. Une session existante et inactive est requise. Aucun changement.",
                      started: "Diagnostic de latence lancé. Échantillons précédents effacés.",
                      disabled: "Diagnostic désactivé. Utilisez /latency start.", stopped: "Diagnostic désactivé ; échantillons effacés.",
                      turns: "Demandes conservées", legend: "Observées / non observées · — = aucun échantillon",
                      labels: ["Entrée → image au routeur", "Entrée → décision du routeur", "Entrée → premier aperçu partiel du modèle", "Entrée → envoi au panneau",
                               "Entrée → transmission à l’exécuteur", "Entrée → effet local confirmé", "Arrêt → révocation du tour"],
                      scope: "Entrée : admission du tour par le coordinateur ; arrêt : début du traitement de l’interruption jusqu’à la révocation du tour. Aperçu : premier fragment de réponse du planificateur accepté pour le tour, y compris d’un brouillon adopté. Sans aperçu ou avec une réponse locale, aucun échantillon. Ne mesure ni le rendu à l’écran, ni le délai du premier jeton, ni la latence isolée du modèle ; aucune comparaison entre applications.")
            case .german:
                .init(title: "Lokale Latenz (im Speicher)", help: "Gib /latency start, /latency show oder /latency stop ein.",
                      unavailable: "Latenz nicht verfügbar. Eine bestehende inaktive Sitzung ist erforderlich. Nichts geändert.",
                      started: "Latenzdiagnose gestartet. Frühere Messwerte gelöscht.",
                      disabled: "Diagnose aus. Verwende /latency start.", stopped: "Diagnose aus; Messwerte gelöscht.",
                      turns: "Gespeicherte Anfragen", legend: "Gemessen / nicht gemessen · — = kein Messwert",
                      labels: ["Eingabe → Bild beim Router", "Eingabe → Routerentscheidung", "Eingabe → erste Vorschau der Modellantwort", "Eingabe → Übergabe an Anzeige",
                               "Eingabe → Übergabe an Ausführung", "Eingabe → bestätigter lokaler Effekt", "Stopp → Widerruf der Anfrage"],
                      scope: "Eingabe beginnt mit der Zulassung der Anfrage im Koordinator; Stopp misst vom Beginn der Unterbrechungsverarbeitung bis zum Widerruf der Anfragegeneration. Vorschau: erste akzeptierte Teilantwort des Planers für die Anfrage, auch aus einem übernommenen Entwurf. Lokale Antworten oder Antworten ohne Vorschau bleiben ohne Messwert. Misst weder die Bildschirmausgabe noch den ersten Token oder die isolierte Modelllatenz; kein App-Vergleich.")
            case .japanese:
                .init(title: "ローカル遅延（メモリー内）", help: "/latency start、/latency show、/latency stop のいずれかを入力してください。",
                      unavailable: "遅延診断には待機中の既存セッションが必要です。変更はありません。",
                      started: "遅延診断を開始しました。以前の測定値は消去しました。",
                      disabled: "診断は無効です。/latency start を使用してください。", stopped: "診断を停止し、測定値を消去しました。",
                      turns: "保持した依頼数", legend: "測定あり / 測定なし · — = 測定値なし",
                      labels: ["入力 → ルーターの画像", "入力 → ルーターの判断", "入力 → モデル応答の最初のプレビュー", "入力 → パネルへの送信",
                               "入力 → 実行器への引き渡し", "入力 → 確認済みのローカル効果", "停止 → ターンの無効化"],
                      scope: "入力はコーディネーターでの依頼受付から、停止は中断処理の開始からそのターンの無効化までを測定します。プレビューは、当該ターンで受理されたプランナー応答の最初の断片です。採用済みの下書きも含みます。ローカル応答やプレビューのない応答は測定対象外です。画面描画、最初のトークン、モデル単体の遅延は測定しません。アプリ間の比較ではありません。")
            case .chinese:
                .init(title: "本地延迟（仅内存）", help: "输入 /latency start、/latency show 或 /latency stop。",
                      unavailable: "延迟诊断不可用，需要现有的空闲会话。没有任何更改。",
                      started: "已启动延迟诊断。此前的样本已清除。",
                      disabled: "诊断已关闭。请使用 /latency start。", stopped: "诊断已关闭；样本已清除。",
                      turns: "保留的请求数", legend: "已观测 / 未观测 · — = 无样本",
                      labels: ["输入 → 路由器收到图像", "输入 → 路由器决策", "输入 → 模型回复的首个预览", "输入 → 提交至面板",
                               "输入 → 交给执行器", "输入 → 已确认的本地效果", "停止 → 撤销本轮请求"],
                      scope: "输入从协调器受理本轮请求开始计时；停止仅测量从进入中断处理到本轮失效的时间。预览是本轮受理的首个规划器回复片段，也包括已采用的草稿。本地回复或无预览的回复没有样本。不测量屏幕绘制、首个令牌时间，也不单独测量模型延迟；不是应用之间的比较。")
            }
        }
    }
}
