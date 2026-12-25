import Foundation

/// The rule of `appText`, for the targets below the runtime: Portuguese when it is this Mac's first language,
/// English otherwise.
package func localizedText(_ portuguese: String, _ english: String,
                           _ preferredLanguages: [String] = Locale.preferredLanguages) -> String {
    (preferredLanguages.first?.lowercased().hasPrefix("pt") ?? false) ? portuguese : english
}

/// An explicit regional variant, without replacing words in caller-supplied data.
package func localizedText(_ portuguese: String, _ english: String, portugal: String,
                           _ preferredLanguages: [String]) -> String {
    if preferredLanguages.first?.replacingOccurrences(of: "_", with: "-").lowercased() == "pt-pt" {
        return portugal
    }
    return localizedText(portuguese, english, preferredLanguages)
}
