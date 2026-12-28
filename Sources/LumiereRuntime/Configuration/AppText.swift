import Foundation
import LumiereCore

/// Legacy bilingual selection. Explicit speech/recognition preferences are not UI preferences.
public func appText(_ portuguese: String, _ english: String,
                    preferredLanguages: [String] = Locale.preferredLanguages) -> String {
    (preferredLanguages.first?.lowercased().hasPrefix("pt") ?? false) ? portuguese : english
}

/// Use only on vetted, visible Windows presentation strings. Keep the existing Mac language behavior.
public func interfaceAppText(_ portuguese: String, _ english: String,
                             language: InterfaceLanguage = .current()) -> String {
    #if os(Windows)
    return InterfaceText.localized(portuguese, english: english, language: language)
    #else
    return appText(portuguese, english)
    #endif
}

/// Render the original Swift markers as explicit, inert values, not executable catalog expressions.
public func interfaceAppText(_ portuguese: String, _ english: String, arguments: [String: String],
                             language: InterfaceLanguage = .current()) -> String {
    #if os(Windows)
    return InterfaceText.formatted(portuguese, arguments: arguments, english: english, language: language)
    #else
    return InterfaceText.filling(appText(portuguese, english), arguments: arguments)
    #endif
}
