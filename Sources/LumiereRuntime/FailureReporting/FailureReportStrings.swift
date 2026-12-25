import Foundation

/// User-facing failure-reporting copy, ready for the future onboarding and report windows.
/// Portuguese is used when the first preferred system language is Portuguese; otherwise English.
public enum FailureReportStrings: Sendable {
    public static func isPortuguese(_ preferredLanguages: [String] = Locale.preferredLanguages) -> Bool {
        preferredLanguages.first?.lowercased().hasPrefix("pt") ?? false
    }

    public static func consentTitle(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        localized("Guardar registros de erro neste Mac?", "Keep error logs on this Mac?", preferredLanguages)
    }

    public static func consentBody(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        localized(
            "Fica desligado por padrão. Se você aceitar, erros curtos e limpos serão guardados somente neste Mac. Nada é enviado automaticamente. Desligar apaga os registros.",
            "Off by default. If you accept, short, redacted errors are stored only on this Mac. Nothing is sent automatically. Turning it off deletes the logs.",
            preferredLanguages
        )
    }

    public static func consentAccept(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        localized("Aceitar guardar localmente", "Allow local logging", preferredLanguages)
    }

    public static func consentDecline(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        localized("Não, obrigado", "No, thanks", preferredLanguages)
    }

    public static func reportAction(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        localized("Relatar falha", "Report a problem", preferredLanguages)
    }

    public static func previewTitle(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        localized("Revise antes de copiar ou salvar", "Review before copying or saving", preferredLanguages)
    }

    public static func previewBody(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        localized(
            "Veja todo o conteúdo do relatório. Nada sai deste Mac: você copia ou salva o arquivo e decide onde partilhá-lo. Não inclua dados pessoais no comentário.",
            "Review the whole report. Nothing leaves this Mac: you copy or save the file and decide where to share it. Do not include personal data in your comment.",
            preferredLanguages
        )
    }

    public static func commentPlaceholder(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        localized("O que você estava tentando fazer? (opcional)", "What were you trying to do? (optional)", preferredLanguages)
    }

    private static func localized(
        _ portuguese: String,
        _ english: String,
        _ preferredLanguages: [String]
    ) -> String {
        isPortuguese(preferredLanguages) ? portuguese : english
    }
}
