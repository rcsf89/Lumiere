import Foundation

/// A portable error type shared by the core, providers and platform adapters.
public enum LumiereError: Error, Hashable, Codable, Sendable {
    case permissionDenied(Permission)
    case missingCapability(String)
    case providerUnavailable(String)
    case network(String)
    case http(status: Int, bodyPreview: String)
    case decoding(String)
    case timeout
    case cancelled
    case unsupported(String)
    case invalidInput(String)
    case system(operation: String, code: Int32)
    case elementNotFound(ElementID)
}

/// Closed, app-owned presentation reasons for input failures. Associated values
/// of arbitrary provider errors are never copied to the UI. These fixed codes
/// travel through the existing LumiereError contract; no approval is implied.
public enum VoiceInputFailureReason: String, CaseIterable, Sendable {
    case engineMissing
    case modelUnavailable
    case selectionInvalid
    case languageUnsupported
    case engineBusy
    case modelPreparationFailed
    case microphoneDenied
    case microphoneUnavailable
    case captureInterrupted
    case recognitionFailed
    case recognitionTimeout

    private static let prefix = "voice-input:"
    public var error: LumiereError {
        let code = Self.prefix + rawValue
        return self == .languageUnsupported ? .unsupported(code) : .providerUnavailable(code)
    }

    public static func recognize(_ error: any Error) -> Self? {
        guard let error = error as? LumiereError else { return nil }
        switch error {
        case .permissionDenied(.microphone), .providerUnavailable("microphone-denied"):
            return .microphoneDenied
        case .system("audio.input", _):
            return .captureInterrupted
        case let .providerUnavailable(code) where code.hasPrefix(prefix),
             let .unsupported(code) where code.hasPrefix(prefix):
            return Self(rawValue: String(code.dropFirst(prefix.count)))
        default:
            return nil
        }
    }

    /// The same seven acknowledged presentation languages as InterfaceText.
    /// No interpolated user text, paths, provider details or OS error codes.
    public func interfaceMessage(language: InterfaceLanguage) -> String {
        let action: String = switch self {
        case .engineMissing: Self.text(language,
            "O motor de voz não está incluído nesta versão. Escolhe um motor disponível nas Definições.",
            "This speech engine is not included in this build. Choose an available engine in Settings.",
            "Este motor de voz no está incluido en esta versión. Elige uno disponible en Ajustes.",
            "Ce moteur vocal n’est pas inclus dans cette version. Choisissez un moteur disponible dans les paramètres.",
            "Diese Version enthält das Sprachmodul nicht. Wähle ein verfügbares Modul in den Einstellungen.",
            "このバージョンには音声エンジンが含まれていません。設定で利用可能なエンジンを選んでください。",
            "此版本未包含该语音引擎。请在设置中选择可用的引擎。")
        case .modelUnavailable: Self.text(language,
            "O modelo de voz local aprovado está indisponível ou não foi validado. Confirma a versão instalada.",
            "The approved local speech model is unavailable or could not be verified. Check the installed version.",
            "El modelo de voz local aprobado no está disponible o no se ha podido validar. Comprueba la versión instalada.",
            "Le modèle vocal local approuvé est indisponible ou n’a pas pu être vérifié. Vérifiez la version installée.",
            "Das freigegebene lokale Sprachmodell ist nicht verfügbar oder konnte nicht geprüft werden. Prüfe die installierte Version.",
            "承認済みのローカル音声モデルが利用できないか、検証できませんでした。インストール済みのバージョンを確認してください。",
            "已批准的本地语音模型不可用或无法验证。请检查已安装的版本。")
        case .selectionInvalid: Self.text(language,
            "A seleção do motor ou modelo de voz local não é válida. Escolhe uma opção incluída nas Definições.",
            "The local speech engine or model selection is invalid. Choose an included option in Settings.",
            "La selección del motor o modelo de voz local no es válida. Elige una opción incluida en Ajustes.",
            "La sélection du moteur ou du modèle vocal local n’est pas valide. Choisissez une option incluse dans les paramètres.",
            "Die Auswahl des lokalen Sprachmoduls oder Modells ist ungültig. Wähle eine enthaltene Option in den Einstellungen.",
            "ローカル音声エンジンまたはモデルの選択が無効です。設定で同梱の項目を選んでください。",
            "本地语音引擎或模型的选择无效。请在设置中选择已包含的选项。")
        case .languageUnsupported: Self.text(language,
            "O motor de voz escolhido não reconhece este idioma. Escolhe um idioma suportado nas Definições.",
            "The selected speech engine cannot recognise this language. Choose a supported language in Settings.",
            "El motor de voz elegido no reconoce este idioma. Elige un idioma compatible en Ajustes.",
            "Le moteur vocal sélectionné ne reconnaît pas cette langue. Choisissez une langue prise en charge dans les paramètres.",
            "Das gewählte Sprachmodul erkennt diese Sprache nicht. Wähle eine unterstützte Sprache in den Einstellungen.",
            "選択した音声エンジンはこの言語を認識できません。設定で対応言語を選んでください。",
            "所选语音引擎无法识别此语言。请在设置中选择受支持的语言。")
        case .engineBusy: Self.text(language,
            "O motor de voz local está ocupado. Espera um pouco e ativa a escuta novamente.",
            "The local speech engine is busy. Wait a moment, then start listening again.",
            "El motor de voz local está ocupado. Espera un momento y vuelve a activar la escucha.",
            "Le moteur vocal local est occupé. Patientez un instant, puis relancez l’écoute.",
            "Das lokale Sprachmodul ist beschäftigt. Warte kurz und starte die Spracheingabe erneut.",
            "ローカル音声エンジンは処理中です。少し待ってから音声入力を再開してください。",
            "本地语音引擎正忙。请稍候，再次启动语音输入。")
        case .modelPreparationFailed: Self.text(language,
            "Não consegui preparar o modelo de voz local. Tenta novamente ou confirma a versão instalada.",
            "The local speech model could not be prepared. Try again or check the installed version.",
            "No se ha podido preparar el modelo de voz local. Inténtalo de nuevo o comprueba la versión instalada.",
            "Le modèle vocal local n’a pas pu être préparé. Réessayez ou vérifiez la version installée.",
            "Das lokale Sprachmodell konnte nicht vorbereitet werden. Versuche es erneut oder prüfe die installierte Version.",
            "ローカル音声モデルを準備できませんでした。再試行するか、インストール済みのバージョンを確認してください。",
            "无法准备本地语音模型。请重试或检查已安装的版本。")
        case .microphoneDenied: Self.text(language,
            "O Windows não permite o acesso ao microfone. Verifica as permissões de microfone do Windows.",
            "Windows has denied microphone access. Check the Windows microphone permissions.",
            "Windows ha denegado el acceso al micrófono. Comprueba los permisos del micrófono de Windows.",
            "Windows a refusé l’accès au microphone. Vérifiez les autorisations du microphone dans Windows.",
            "Windows hat den Mikrofonzugriff verweigert. Prüfe die Mikrofonberechtigungen in Windows.",
            "Windows がマイクへのアクセスを拒否しました。Windows のマイクのアクセス許可を確認してください。",
            "Windows 已拒绝麦克风访问。请检查 Windows 的麦克风权限。")
        case .microphoneUnavailable: Self.text(language,
            "Não consegui abrir o microfone. Confirma o dispositivo selecionado nas Definições.",
            "The microphone could not be opened. Check the selected device in Settings.",
            "No se ha podido abrir el micrófono. Comprueba el dispositivo seleccionado en Ajustes.",
            "Le microphone n’a pas pu être ouvert. Vérifiez le périphérique sélectionné dans les paramètres.",
            "Das Mikrofon konnte nicht geöffnet werden. Prüfe das ausgewählte Gerät in den Einstellungen.",
            "マイクを開けませんでした。設定で選択したデバイスを確認してください。",
            "无法打开麦克风。请在设置中检查所选设备。")
        case .captureInterrupted: Self.text(language,
            "A captura de som foi interrompida. Confirma o microfone e repete o pedido completo.",
            "Audio capture was interrupted. Check the microphone and repeat the complete request.",
            "La captura de sonido se ha interrumpido. Comprueba el micrófono y repite la solicitud completa.",
            "La capture audio a été interrompue. Vérifiez le microphone et répétez la demande complète.",
            "Die Audioaufnahme wurde unterbrochen. Prüfe das Mikrofon und wiederhole die vollständige Anfrage.",
            "音声の取り込みが中断されました。マイクを確認し、リクエスト全体をもう一度話してください。",
            "音频采集已中断。请检查麦克风，并完整重述请求。")
        case .recognitionFailed: Self.text(language,
            "Não consegui reconhecer a frase. Repete o pedido completo.",
            "The speech could not be recognised. Repeat the complete request.",
            "No se ha podido reconocer la frase. Repite la solicitud completa.",
            "La phrase n’a pas pu être reconnue. Répétez la demande complète.",
            "Die Sprache konnte nicht erkannt werden. Wiederhole die vollständige Anfrage.",
            "音声を認識できませんでした。リクエスト全体をもう一度話してください。",
            "无法识别语音。请完整重述请求。")
        case .recognitionTimeout: Self.text(language,
            "O reconhecimento local demorou demasiado. Repete o pedido numa frase mais curta.",
            "Local recognition timed out. Repeat the request in a shorter sentence.",
            "El reconocimiento local ha tardado demasiado. Repite la solicitud con una frase más corta.",
            "La reconnaissance locale a dépassé le délai. Répétez la demande avec une phrase plus courte.",
            "Die lokale Erkennung hat zu lange gedauert. Wiederhole die Anfrage in einem kürzeren Satz.",
            "ローカル音声認識がタイムアウトしました。短い文でリクエストを繰り返してください。",
            "本地识别超时。请用较短的句子重述请求。")
        }
        let fallback = Self.text(language, "Podes escrever o pedido.", "You can type your request.",
            "Puedes escribir tu solicitud.", "Vous pouvez saisir votre demande au clavier.",
            "Du kannst deine Anfrage eintippen.", "リクエストはテキストで入力できます。", "你也可以输入文字请求。")
        return action + " " + fallback
    }

    private static func text(_ language: InterfaceLanguage, _ pt: String, _ en: String,
                             _ es: String, _ fr: String, _ de: String, _ ja: String, _ zh: String) -> String {
        switch language {
        case .portuguese: pt
        case .english: en
        case .spanish: es
        case .french: fr
        case .german: de
        case .japanese: ja
        case .chinese: zh
        }
    }
}
