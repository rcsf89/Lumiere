import Foundation

/// The language the person speaks to the app, and the one it speaks back in.
public enum SpeechLanguage: String, CaseIterable, Hashable, Sendable {
    case automatic
    case portuguesePortugal
    case portuguese // Existing stored preference: Brazilian Portuguese.
    case english

    #if os(Windows)
    // Lumière is a separate application. Do not silently adopt Versailles' saved accent.
    public static let defaultsKey = "Lumiere.speechLanguage"
    #else
    public static let defaultsKey = "Versailles.speechLanguage"
    #endif

    /// Keep the stored variant. A fresh Windows installation starts in European Portuguese.
    public static func current(in defaults: UserDefaults = .standard) -> SpeechLanguage {
        guard let stored = defaults.string(forKey: defaultsKey) else {
            #if os(Windows)
            return .portuguesePortugal
            #else
            return .automatic
            #endif
        }
        return SpeechLanguage(rawValue: stored) ?? .automatic
    }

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
        case .english: "English"
        }
    }
}
