import Foundation

/// The language the person speaks to the app, and the one it speaks back in.
public enum SpeechLanguage: String, CaseIterable, Hashable, Sendable {
    case automatic
    case portuguesePortugal
    case portuguese // Existing stored preference: Brazilian Portuguese.
    case english
    #if os(Windows)
    case spanish, french, german, japanese, chinese
    #endif

    // Only the application's own preference key is read. Do not import another
    // application's stored voice or change an existing explicit choice.
    public static let defaultsKey = "Lumiere.speechLanguage"

    /// Keep the stored variant. A fresh Windows installation starts in European Portuguese.
    public static func current(in defaults: UserDefaults = .standard) -> SpeechLanguage {
        guard let stored = defaults.string(forKey: defaultsKey) else {
            #if os(Windows)
            return .portuguesePortugal
            #else
            return .automatic
            #endif
        }
        if let language = SpeechLanguage(rawValue: stored) { return language }
        // Older/manual settings may store the explicit locale instead of the
        // selector's raw value. A Portugal locale must not enter automatic mode
        // and accidentally select a different regional voice. The historical
        // raw value "portuguese" continues to mean Brazilian Portuguese.
        switch stored.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().replacingOccurrences(of: "_", with: "-") {
        case "pt-pt", "pt-latn-pt": return .portuguesePortugal
        case "pt-br", "pt-latn-br": return .portuguese
        #if os(Windows)
        case "en", "en-us": return .english
        case "es", "es-es": return .spanish
        case "fr", "fr-fr": return .french
        case "de", "de-de": return .german
        case "ja", "ja-jp": return .japanese
        case "zh", "zh-cn", "zh-hans", "zh-hans-cn": return .chinese
        #endif
        default: return .automatic
        }
    }

    #if os(Windows)
    /// Automatic local recognition follows the ordered system languages.
    /// Neither the UI preference nor the country used for date formatting
    /// should turn a French request into a Portuguese one.
    public func localRecognitionLocale(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        guard self == .automatic else { return locale() }
        for tag in preferredLanguages {
            let parts = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
            guard let primary = parts.first else { continue }
            switch primary {
            case "pt":
                let core = parts.dropFirst().prefix(while: { $0.count != 1 })
                // Keep an explicit Brazilian variant unsupported by this engine.
                if core.contains("br") { return "pt-BR" }
                if let region = core.first(where: { $0.count == 2 }), region != "pt" { continue }
                return "pt-PT"
            case "en": return "en-US"
            case "es": return "es-ES"
            case "fr": return "fr-FR"
            case "de": return "de-DE"
            case "ja": return "ja-JP"
            case "zh": return "zh-CN"
            default: continue
            }
        }
        return "pt-PT"
    }
    #endif

    /// The locale for recognition and for the voice right now.
    public static func currentLocale(in defaults: UserDefaults = .standard) -> String {
        current(in: defaults).locale()
    }

    /// In automatic mode an explicit Portuguese variant wins over the system region.
    public func locale(
        preferredLanguages: [String] = Locale.preferredLanguages,
        region: String? = Locale.current.region?.identifier
    ) -> String {
        switch self {
        case .portuguesePortugal: return "pt-PT"
        case .portuguese: return "pt-BR"
        #if os(Windows)
        case .spanish: return "es-ES"
        case .french: return "fr-FR"
        case .german: return "de-DE"
        case .japanese: return "ja-JP"
        case .chinese: return "zh-CN"
        #endif
        case .english: return "en-US"
        case .automatic:
            let country = region?.uppercased()
            for tag in preferredLanguages {
                let parts = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
                guard parts.first == "pt" else { continue }
                // A script may precede the region. Ignore extensions and private-use subtags.
                let core = parts.dropFirst().prefix(while: { $0.count != 1 })
                if let variant = core.first(where: { $0.count == 2 }) {
                    if variant == "pt" { return "pt-PT" }
                    if variant == "br" { return "pt-BR" }
                }
                return country == "PT" ? "pt-PT" : "pt-BR"
            }
            if country == "PT" { return "pt-PT" }
            return country == "BR" ? "pt-BR" : "en-US"
        }
    }

    /// The Windows voice uses the user's explicit preference, including for
    /// short, locally generated status messages. Keep Mac's prior system-language rule.
    public static func preferredReplyLanguages() -> [String] {
        #if os(Windows)
        [currentLocale()]
        #else
        Locale.preferredLanguages
        #endif
    }

    /// The selector in Settings › Voice.
    public static func settingTitle(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        appText("Idioma da fala", "Speech language", preferredLanguages: preferredLanguages)
    }

    /// Each language is named in itself, so it is found whatever the app's language.
    public func title(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        switch self {
        case .automatic: appText("Automático", "Automatic", preferredLanguages: preferredLanguages)
        case .portuguesePortugal: "Português (Portugal)"
        case .portuguese: "Português (Brasil)"
        #if os(Windows)
        case .spanish: "Español"
        case .french: "Français"
        case .german: "Deutsch"
        case .japanese: "日本語"
        case .chinese: "简体中文"
        #endif
        case .english: "English"
        }
    }
}
