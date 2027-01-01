import Foundation

/// Display language only. This preference never selects a model, a recognizer or a voice.
public enum InterfaceLanguage: String, CaseIterable, Codable, Hashable, Sendable {
    case portuguese = "pt-PT"
    case english = "en"
    case spanish = "es-ES"
    case french = "fr-FR"
    case german = "de-DE"
    case japanese = "ja-JP"
    case chinese = "zh-CN"

    public static let defaultsKey = "interfaceLanguage"

    public var nativeName: String {
        switch self {
        case .portuguese: "Português (Portugal)"
        case .english: "English"
        case .spanish: "Español"
        case .french: "Français"
        case .german: "Deutsch"
        case .japanese: "日本語"
        case .chinese: "简体中文"
        }
    }

    public static func current(in defaults: UserDefaults = .standard) -> Self {
        if let raw = defaults.string(forKey: defaultsKey), let saved = Self(rawValue: raw) { return saved }
        #if os(Windows)
        return .portuguese
        #else
        return Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true ? .portuguese : .english
        #endif
    }

    public static func save(_ language: Self, in defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: defaultsKey)
    }

    fileprivate var column: Int {
        switch self {
        case .portuguese: 2
        case .english: 3
        case .spanish: 4
        case .french: 5
        case .german: 6
        case .japanese: 7
        case .chinese: 8
        }
    }
}

/// For explicitly migrated presentation occurrences, never parser input, model output,
/// permission checks, provider IDs, executable commands, or arbitrary user strings.
/// Strings are handled locally; no filesystem resource or network dependency.
public enum InterfaceText {
    private struct Tables: Sendable {
        var ids: [String: [String]] = [:]
        var sources: [String: String] = [:]
        init() {
            guard let rows = try? JSONDecoder().decode([[String]].self, from: Data(EmbeddedInterfaceCatalog.json.utf8)) else { return }
            var ambiguous = Set<String>()
            for row in rows where row.count == 9 && row.allSatisfy({ !$0.isEmpty }) {
                let (id, source) = (row[0], row[1])
                guard ids[id] == nil else { continue }
                ids[id] = row
                if sources[source] != nil { ambiguous.insert(source) }
                else { sources[source] = id }
            }
            for source in ambiguous { sources.removeValue(forKey: source) }
        }
        func value(_ source: String, language: InterfaceLanguage) -> String? {
            guard let id = sources[source] else { return nil }
            return ids[id]?[language.column]
        }
    }
    private static let tables = Tables()
    static var catalogCount: Int { tables.ids.count }

    /// Return the seven compiled, fixed variants only for a reviewed source. An
    /// ambiguous, unknown or parameterised source is never used as a descriptor.
    /// Callers must distinguish fixed program messages from arbitrary external text.
    public static func fixedDisplayVariants(forReviewedSource source: String) -> [String]? {
        guard let id = tables.sources[source], let row = tables.ids[id],
              row.count == 9, !row.dropFirst().contains(where: { $0.contains(#"\("#) }) else { return nil }
        return InterfaceLanguage.allCases.map { row[$0.column] }
    }

    private static func template(_ source: String, english: String?, language: InterfaceLanguage) -> String {
        if let value = tables.value(source, language: language) { return value }
        if let english, let value = tables.value(english, language: language) { return value }
        return language == .english ? english ?? source : source
    }

    public static func localized(_ source: String, english: String? = nil,
                                 language: InterfaceLanguage = .current()) -> String {
        let value = template(source, english: english, language: language)
        // Missing arguments should never expose Swift interpolation expressions in the interface.
        return value.contains(#"\("#) ? "…" : value
    }

    public static func localized(id: String, fallback: String,
                                 language: InterfaceLanguage = .current()) -> String {
        // A stale ID must not replace an unrelated source/confirmation message.
        let row = tables.ids[id]
        let value = row?[1] == fallback ? (row?[language.column] ?? fallback) : fallback
        return value.contains(#"\("#) ? "…" : value
    }

    /// The keys are exact, reviewed interpolation markers (e.g. #"\(name)"#).
    /// Values are inert, already-presentable strings. May reorder, never eval, recursively
    /// replace or parse substituted data. An invalid translation uses the complete source.
    public static func formatted(_ source: String, arguments: [String: String],
                                 english: String? = nil, language: InterfaceLanguage = .current()) -> String {
        let fallback = language == .english ? (english ?? source) : source
        guard let (base, originalCounts) = render(source, arguments: arguments) else { return "…" }
        let translated = template(source, english: english, language: language)
        if let (shown, counts) = render(translated, arguments: arguments), counts == originalCounts { return shown }
        if fallback != source, let (shown, counts) = render(fallback, arguments: arguments), counts == originalCounts { return shown }
        return base
    }

    /// For legacy PT/EN surfaces: render explicit arguments without consulting a catalog.
    public static func filling(_ source: String, arguments: [String: String]) -> String {
        render(source, arguments: arguments)?.0 ?? "…"
    }

    private static func render(_ format: String, arguments: [String: String]) -> (String, [String: Int])? {
        let keys = arguments.keys.sorted { $0.count > $1.count }
        guard keys.allSatisfy({ $0.hasPrefix(#"\("#) && $0.hasSuffix(")") && $0.count > 3 }) else { return nil }
        var counts: [String: Int] = [:]
        var out = ""
        var start = format.startIndex
        while let mark = format.range(of: #"\("#, range: start..<format.endIndex) {
            out += format[start..<mark.lowerBound]
            let rest = format[mark.lowerBound...]
            guard let key = keys.first(where: { rest.hasPrefix($0) }), let value = arguments[key] else { return nil }
            out += value
            counts[key, default: 0] += 1
            start = format.index(mark.lowerBound, offsetBy: key.count)
        }
        out += format[start...]
        return counts.count == arguments.count ? (out, counts) : nil
    }
}
