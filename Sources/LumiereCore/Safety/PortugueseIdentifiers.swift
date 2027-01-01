import Foundation

/// Portuguese identifier recognition for pre-egress redaction.
///
/// Every unlabelled shape is checksum- or structure-validated so ordinary
/// numbers (orders, amounts, dates) survive: a bare 9-digit run is only a
/// NIF when its mod-11 check digit and leading-digit class agree, and a
/// PT IBAN only when mod-97 == 1. Labelled shapes (MB WAY, cartão de
/// cidadão) redact on the label's authority, like labelled government IDs.
public enum PortugueseIdentifiers {
    /// PT NIF check: 9 digits, valid leading class, mod-11 check digit.
    public static func isValidNIF(_ digits: String) -> Bool {
        let values = digits.compactMap { $0.wholeNumberValue }
        guard values.count == 9, digits.count == 9 else { return false }
        guard [1, 2, 3, 5, 6, 7, 8, 9].contains(values[0]) else { return false }
        guard Set(values).count > 1 else { return false }
        var sum = 0
        for index in 0..<8 { sum += values[index] * (9 - index) }
        var check = 11 - (sum % 11)
        if check >= 10 { check = 0 }
        return check == values[8]
    }

    /// PT IBAN check: PT + 2 check digits + 21 digits, mod-97 == 1.
    public static func isValidPortugueseIBAN(_ compact: String) -> Bool {
        let upper = compact.uppercased()
        guard upper.count == 25, upper.hasPrefix("PT") else { return false }
        guard upper.dropFirst(2).allSatisfy({ $0.isNumber }) else { return false }
        // Rearranged: BBAN + "PT" (2529) + check digits; mod-97 in chunks.
        let rearranged = String(upper.dropFirst(4)) + "2529" + String(upper.dropFirst(2).prefix(2))
        var remainder = 0
        for character in rearranged {
            guard let digit = character.wholeNumberValue else { return false }
            remainder = (remainder * 10 + digit) % 97
        }
        return remainder == 1
    }

    /// PT mobile (MB WAY numbers are mobiles): 9[1236] + 7 digits.
    public static func isPortugueseMobile(_ digits: String) -> Bool {
        let values = digits.compactMap { $0.wholeNumberValue }
        return values.count == 9 && digits.count == 9
            && values[0] == 9 && [1, 2, 3, 6].contains(values[1])
    }

    private static let ibanRegex = try? NSRegularExpression(
        pattern: #"(?i)(?<![A-Za-z0-9])PT\d{2}(?:[ ]?\d{4}){5}[ ]?\d(?!\d)"#)
    // Capture group includes the +351/00351 prefix so it is redacted too:
    // "mbway +351961234567" -> "mbway <redacted:mb-way>".
    private static let mbWayRegex = try? NSRegularExpression(
        pattern: #"(?i)\bMB\s?WAY\b\s*(?:n[ºo.]?\s*)?[:=]?\s*((?:\+351|00351)?[ ]?9[1236]\d[ ]?\d{3}[ ]?\d{3})(?!\d)"#)
    private static let citizenCardRegex = try? NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])\d{8}[ ]?\d[ ]?[A-Z]{2}\d(?![A-Za-z0-9])"#)
    private static let labelledCitizenCardRegex = try? NSRegularExpression(
        pattern: #"(?i)\b(?:cart[aã]o\s+de\s+cidad[aã]o|CC)\b\s*(?:n[ºo.]?\s*)?[:=]?\s*(\d{8}[ ]?\d(?:[ ]?[A-Z]{2}\d)?)(?!\d)"#)
    private static let nifRegex = try? NSRegularExpression(
        pattern: #"(?<!\d)(?:\d{9}|\d{3}[ .]\d{3}[ .]\d{3})(?!\d)"#)

    private static func redact(
        _ regex: NSRegularExpression?, in text: String, placeholder: String,
        group: Int = 0, validate: (String) -> Bool = { _ in true }
    ) -> RedactedText {
        guard let regex else { return RedactedText(text: text, report: .empty) }
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        var ranges: [Range<String.Index>] = []
        for match in regex.matches(in: text, range: whole) {
            let nsRange = match.range(at: group)
            guard nsRange.location != NSNotFound,
                  let range = Range(nsRange, in: text),
                  validate(String(text[range])) else { continue }
            ranges.append(range)
        }
        guard !ranges.isEmpty else { return RedactedText(text: text, report: .empty) }
        var result = text
        for range in ranges.reversed() { result.replaceSubrange(range, with: placeholder) }
        return RedactedText(text: result,
                            report: RedactionReport(replacements: ranges.count, categories: []))
    }

    public static func redactIBANs(in text: String) -> RedactedText {
        var result = redact(ibanRegex, in: text, placeholder: "<redacted:iban>") {
            isValidPortugueseIBAN($0.replacingOccurrences(of: " ", with: ""))
        }
        if result.report.replacements > 0 { result.report.categories = [.bankAccount] }
        return result
    }

    public static func redactMBWay(in text: String) -> RedactedText {
        var result = redact(mbWayRegex, in: text, placeholder: "<redacted:mb-way>", group: 1) {
            var digits = $0.replacingOccurrences(of: " ", with: "")
            if digits.hasPrefix("+351") { digits = String(digits.dropFirst(4)) }
            else if digits.hasPrefix("00351") { digits = String(digits.dropFirst(5)) }
            return isPortugueseMobile(digits)
        }
        if result.report.replacements > 0 { result.report.categories = [.mobilePayment] }
        return result
    }

    public static func redactCitizenCards(in text: String) -> RedactedText {
        let labelled = redact(labelledCitizenCardRegex, in: text,
                              placeholder: "<redacted:government-id>", group: 1)
        let bare = redact(citizenCardRegex, in: labelled.text,
                          placeholder: "<redacted:government-id>")
        var report = labelled.report.merged(bare.report)
        if report.replacements > 0 { report.categories = [.governmentID] }
        return RedactedText(text: bare.text, report: report)
    }

    public static func redactNIFs(in text: String) -> RedactedText {
        var result = redact(nifRegex, in: text, placeholder: "<redacted:government-id>") {
            isValidNIF($0.filter { $0.isNumber })
        }
        if result.report.replacements > 0 { result.report.categories = [.governmentID] }
        return result
    }
}
