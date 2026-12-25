import Foundation

/// The language the person speaks to the app, and the one it speaks back in.
public enum SpeechLanguage: String, CaseIterable, Hashable, Sendable {
    case automatic
    case portuguesePortugal
    case portuguese // Existing stored preference: Brazilian Portuguese.
    case english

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
        default: return .automatic
        }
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
