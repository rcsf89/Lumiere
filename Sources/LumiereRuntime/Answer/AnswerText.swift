import Foundation
import LumiereCore

/// An answer as the person may see it: plain words, with nothing secret read off the screen.
///
/// The text comes from the model, and part of it may come from a page. It is only ever drawn, spoken and copied; here
/// it also loses what could hide something in it, and any password, card or identity number.
enum AnswerText {
    /// More than the pill shows at once, and still a quick answer.
    static let maximumCharacters = 600
    // A compact reply is also the speech payload. At 4,000 UTF-8 bytes it cannot
    // exceed the current PT speech adapter's 4,000-scalar single-request ceiling.
    // The limit is local and applies even when no speech provider is configured.
    static let maximumCompactBytes = 4_000
    static let maximumReadingCharacters = 2400
    static let hidden = "••••"
    // The existing redactor still sees the complete flattened text. Layout is
    // extra work only; cap its input bytes and the number of hard line breaks.
    private static let layoutByteLimit = 32 * 1024
    private static let layoutBreakLimit = 64

    /// `isComplete` false: `text` is still being written. What is not settled yet stays back: the word being written,
    /// and a number until something else follows it, so a card number is never on screen for an instant.
    static func visible(_ text: String, isComplete: Bool, expandedReading: Bool = false,
                        readingLanguage: InterfaceLanguage? = nil, redactor: PrivacyRedactor = PrivacyRedactor()) -> String {
        presentation(text, isComplete: isComplete, expandedReading: expandedReading,
                     readingLanguage: readingLanguage, redactor: redactor).display
    }

    /// The compact speech path keeps its original output, including during a
    /// mid-turn switch back to speech. Reading layout cannot become spoken markup.
    static func presentation(_ source: String, isComplete: Bool, expandedReading: Bool,
                             readingLanguage: InterfaceLanguage? = nil, redactor: PrivacyRedactor = PrivacyRedactor())
        -> (display: String, speech: String) {
        var flat = plain(source)
        let keyBoundary = flat.range(of: "-----BEGIN")
        if let keyBoundary { flat = String(flat[..<keyBoundary.lowerBound]) }
        if !isComplete { flat = settled(flat) }
        // Never redact individual lines, and never apply privacy filters after truncation.
        let safe = withoutPasswords(redactor.redactText(flat).text)
            .replacingOccurrences(of: #"<redacted:[a-z-]+>"#, with: hidden, options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let speech = compact(safe)
        guard expandedReading else { return (speech, speech) }
        // Even a perfectly reconstructed layout is unnecessary if anything was
        // masked/removed: fall back to the exact flattened safe representation.
        let canRestore = keyBoundary == nil && source.utf8.count <= layoutByteLimit &&
            safe.utf8.count <= layoutByteLimit && flat.trimmingCharacters(in: .whitespaces).utf8.elementsEqual(safe.utf8)
        let reading = canRestore ? readingLayout(source, safe: safe, isComplete: isComplete) ?? safe : safe
        return (boundedReading(reading, language: readingLanguage), speech)
    }

    private static func compact(_ text: String) -> String {
        if text.utf8.count <= maximumCompactBytes && text.count <= maximumCharacters { return text }
        let marker = "…"
        var remaining = maximumCompactBytes - marker.utf8.count
        var stop = text.startIndex
        for _ in 0..<(maximumCharacters - 1) {
            guard stop != text.endIndex else { break }
            let next = text.index(after: stop)
            let bytes = text[stop..<next].utf8.count
            guard bytes <= remaining else { break }
            remaining -= bytes
            stop = next
        }
        let cut = text[..<stop]
        let end = cut.suffix(maximumCharacters / 4).lastIndex(of: " ") ?? cut.endIndex
        return cut[..<end] + marker
    }

    private static func boundedReading(_ text: String, language: InterfaceLanguage?) -> String {
        guard text.count > maximumReadingCharacters || text.utf8.count > layoutByteLimit else { return text }
        let marker = "\n\n" + InterfaceText.localized(
            "[Resposta encurtada: limite de leitura]", language: language ?? .current())
        let limit = maximumReadingCharacters - marker.count
        var bytesRemaining = layoutByteLimit - marker.utf8.count
        guard limit > 0 && bytesRemaining > 0 else { return "…" }
        // Include the indicator in both character and UTF-8 budgets. An
        // adversarial single grapheme can contain thousands of combining
        // scalars, so a character limit alone is not a storage bound.
        var stop = text.startIndex
        for _ in 0..<limit {
            guard stop != text.endIndex else { break }
            let next = text.index(after: stop)
            let bytes = text[stop..<next].utf8.count
            guard bytes <= bytesRemaining else { break }
            bytesRemaining -= bytes
            stop = next
        }
        let cut = text[..<stop]
        let end = cut.suffix(limit / 4).lastIndex(where: \.isWhitespace) ?? cut.endIndex
        return cut[..<end].trimmingCharacters(in: .whitespacesAndNewlines) + marker
    }

    /// Reconstruction changes only ASCII whitespace between *safe* tokens.
    /// Source tokens are comparison evidence for line positions, never the
    /// material of the result. Partial replies use only the already settled
    /// safe prefix; the rest of the model stream is never reintroduced.
    private static func readingLayout(_ source: String, safe: String, isComplete: Bool) -> String? {
        guard !safe.isEmpty, source.utf8.count <= layoutByteLimit, safe.utf8.count <= layoutByteLimit else { return nil }
        // Work from the same scalar sanitation and markdown delimiters as
        // plain(_:), except LF/CRLF and explicit Unicode line/paragraph breaks.
        var scalars = String.UnicodeScalarView()
        var lastWasCR = false
        for scalar in source.unicodeScalars {
            switch scalar.value {
            case 13: scalars.append("\n")
            case 10: if !lastWasCR { scalars.append("\n") }
            case 0x2028: scalars.append("\n")
            case 0x2029: scalars.append("\n"); scalars.append("\n")
            default:
                switch scalar.properties.generalCategory {
                case .control, .lineSeparator, .paragraphSeparator: scalars.append(" ")
                case .format where scalar.value != 0x200D: continue
                default: scalars.append(scalar)
                }
            }
            lastWasCR = scalar.value == 13
        }
        let layout = String(scalars).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        let safeWords = safe.split(whereSeparator: \.isWhitespace)
        // A synthesized/changed whitespace sequence is not safe to project.
        guard safeWords.joined(separator: " ").utf8.elementsEqual(safe.utf8) else { return nil }
        var result = "", consumed = 0, lastLine = 0, breaks = 0
        for (lineIndex, line) in layout.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            for word in line.split(whereSeparator: \.isWhitespace) {
                guard consumed < safeWords.count else { return isComplete ? nil : result }
                let allowed = safeWords[consumed]
                guard word.utf8.elementsEqual(allowed.utf8) else { return nil }
                if consumed > 0 {
                    let distance = min(2, lineIndex - lastLine)
                    breaks += distance
                    guard breaks <= layoutBreakLimit else { return nil }
                    result += distance == 0 ? " " : distance == 1 ? "\n" : "\n\n"
                }
                result += allowed
                consumed += 1
                lastLine = lineIndex
            }
        }
        return consumed == safeWords.count ? result : nil
    }

    /// One paragraph, with no control character, no invisible one that reorders or hides text, and no markdown.
    private static func plain(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: scalars.append(" ")
            // The joiner holds some emoji together; every other format character is invisible.
            case .format where scalar.value != 0x200D: continue
            default: scalars.append(scalar)
            }
        }
        return String(scalars)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            + (scalars.last.map { $0 == " " } == true ? " " : "")
    }

    private static func settled(_ text: String) -> String {
        guard let space = text.lastIndex(of: " ") else { return "" }
        let whole = text[..<space]
        // Digits with what may stand between those of one number.
        let end = whole.lastIndex { !$0.isNumber && !" .-/".contains($0) }.map(whole.index(after:)) ?? whole.startIndex
        let tail = whole[end...]
        return String(tail.contains(where: \.isNumber) ? whole[..<end] : whole)
    }

    /// Direct ask/refusal notices bypass the planner-answer formatter. Apply
    /// the same explicit identity privacy rule before showing or speaking them.
    static func withoutPasswordsOrLabelledIDs(_ text: String) -> String {
        withoutPasswords(SecretPatternMatcher.redactLabelledGovernmentIDs(in: text).text)
            .replacingOccurrences(of: "<redacted:government-id>", with: hidden)
    }

    /// What follows "a senha é", "o código é", "the PIN is" is hidden to the end of its sentence, also when it is a plain word.
    static func withoutPasswords(_ text: String) -> String {
        PlainPassword.hidden(in: withoutOddWords(text), by: hidden)
    }

    /// "a senha é Abc123", "password: hunter2": a word that no text would have there.
    private static func withoutOddWords(_ text: String) -> String {
        guard let regex = passwords else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let word = text[range]
            let quoted = range.lowerBound > text.startIndex && "\"'“‘«".contains(text[text.index(before: range.lowerBound)])
            let core = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)\"'”’»"))
            guard quoted || core.contains(where: { !$0.isLetter && $0 != "-" }) || core.dropFirst().contains(where: \.isUppercase)
            else { continue }
            result.replaceSubrange(range, with: hidden)
        }
        return result
    }

    private static let passwords = try? NSRegularExpression(
        pattern: #"(?i)\b(?:palavras?[\s\p{Pd}]+passe|senhas?|passwords?|passcodes?|passphrases?|pin|cvv|cvc)\b[^.!?]{0,40}?(?:\s(?:é|e|is|são|are)\s|[:=]\s?)["'“‘«]?([^\s"”’»]+)"#
    )
}
