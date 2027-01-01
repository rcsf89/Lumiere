import LumiereCore

/// Only fixed app-owned messages opt into relabelling. An arbitrary provider
/// diagnostic is always opaque, even when it happens to exactly match wording
/// from the catalog. This value confers no authority to publish a receipt.
struct WindowsSettingsCaption: Sendable {
    let fallback: String
    let bytes: [UInt8]

    static func opaque(_ message: String) -> Self { .init(fallback: message, bytes: []) }

    static func reviewed(source: String, language: InterfaceLanguage) -> Self {
        let fallback = InterfaceText.localized(source, language: language)
        guard let variants = InterfaceText.fixedDisplayVariants(forReviewedSource: source) else {
            return .opaque(fallback)
        }
        return pack(variants, fallback: fallback)
    }

    /// Use only with a closed source enum whose text accepts no user/provider
    /// strings. Language order is the same explicit order as the C ABI.
    static func fixed(language: InterfaceLanguage, _ render: (InterfaceLanguage) -> String) -> Self {
        pack(InterfaceLanguage.allCases.map(render), fallback: render(language))
    }

    private static func pack(_ labels: [String], fallback: String) -> Self {
        guard labels.count == 7, labels.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 2048 &&
            !$0.unicodeScalars.contains(where: {
                switch $0.value {
                case 0...0x1f, 0x7f...0x9f, 0x061c, 0x200e...0x200f, 0x2028...0x202e, 0x2066...0x2069: true
                default: false
                }
            })
        }) else { return .opaque(fallback) }
        var encoded: [UInt8] = []
        for label in labels { encoded.append(contentsOf: label.utf8); encoded.append(0) }
        return .init(fallback: fallback, bytes: encoded)
    }
}

/// A paint ID is neither proof of persistence nor permission to save. Raw
/// full-form JSON, credentials, and activation details never enter this parser.
enum WindowsSettingsSavePresentation {
    static func id(_ value: Any?) -> UInt64? {
        guard let raw=value as? String, (1...20).contains(raw.utf8.count),
              let first=raw.utf8.first, (49...57).contains(first),
              raw.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return UInt64(raw)
    }
    static func busy(in language: InterfaceLanguage) -> WindowsSettingsCaption {
        .fixed(language: language) { language in
            switch language {
            case .portuguese: "Ainda estou a guardar as alterações anteriores. Não iniciei uma nova gravação."
            case .english: "The previous changes are still being saved. I did not start another save."
            case .spanish: "Todavía se están guardando los cambios anteriores. No he iniciado otro guardado."
            case .french: "Les modifications précédentes sont en cours d’enregistrement. Je n’ai pas lancé de nouvel enregistrement."
            case .german: "Die vorherigen Änderungen werden noch gespeichert. Ich habe keinen weiteren Speichervorgang gestartet."
            case .japanese: "前の変更を保存中です。新たな保存は開始していません。"
            case .chinese: "之前的更改仍在保存。未开始新的保存操作。"
            }
        }
    }
}
