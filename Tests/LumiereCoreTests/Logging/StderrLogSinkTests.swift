import Foundation
import Testing
@testable import LumiereCore

@Test func stderrOmitsRawAndEncodedWebDestinationsBeforeFormatting() {
    for value in ["https://example.invalid/?q=fixture-private", "https%253A%252F%252Ffixture-private"] {
        let line = StderrLogSink.formattedLine(level: .debug, category: value, message: "Failed: " + value)
        #expect(line == "[debug] [<redacted-content>] <redacted-content>\n")
    }
}

@Test func stderrLogSinkEscapesLineBreaksAndRedactsSecrets() {
    let line = StderrLogSink.formattedLine(
        level: .error,
        category: "ui\nforged-category",
        message: "first\rsecond\napi_key=stderrsecretvalue123"
    )

    #expect(line.hasSuffix("\n"))
    #expect(!line.dropLast().contains("\n"))
    #expect(!line.dropLast().contains("\r"))
    #expect(line.contains(#"ui\nforged-category"#))
    #expect(line.contains(#"first\rsecond\n"#))
    #expect(!line.contains("stderrsecretvalue123"))
    #expect(line.contains("api_key=<redacted>"))
}

@Test func stderrLogSinkTreatsWriteFailureAsNonFatal() {
    struct ClosedStream: Error {}
    var attempted = false
    StderrLogSink.writeBestEffort(Data("diagnostic".utf8)) { _ in
        attempted = true
        throw ClosedStream()
    }
    #expect(attempted)
}

@Test func stderrLogSinkEscapesAllC0C1AndUnicodeLineSeparatorsInBothFields() {
    let values = Array(UInt32(0)...UInt32(0x1F))
        + Array(UInt32(0x7F)...UInt32(0x9F)) + [0x2028, 0x2029]
    let controls = values.compactMap { Unicode.Scalar($0) }.map { String($0) }.joined()
    let line = StderrLogSink.formattedLine(
        level: .warning, category: "category" + controls, message: "message" + controls
    )
    #expect(line.hasSuffix("\n"))
    let payload = String(line.dropLast())
    #expect(!payload.unicodeScalars.contains { values.contains($0.value) })
    #expect(line.filter(\.isNewline).count == 1)
    #expect(payload.contains(#"\u{1b}"#))
    #expect(payload.contains(#"\u{85}"#))
    #expect(payload.contains(#"\u{2028}"#))
    #expect(payload.contains(#"\u{2029}"#))
    #expect(payload.contains(#"\t"#))
}

@Test func stderrLogSinkPreservesUnicodeAndDistinguishesLiteralEscapes() {
    let text = "Olá 👩‍💻 " + #"\u{1b}"# + " " + "\u{1b}" + " api_key=synthetic-fixture-key"
    let line = StderrLogSink.formattedLine(level: .debug, category: "route", message: text)
    #expect(line == #"[debug] [route] Olá 👩‍💻 \\u{1b} \u{1b} api_key=<redacted>"# + "\n")
    #expect(!line.contains("synthetic-fixture-key"))
}

@Test func stderrLogSinkEscapesExactlyTheBidiControlScalars() {
    // Enumerate the Bidi_Control property independently of the range expression
    // in the formatter (Unicode Character Database PropList.txt).
    let values: [UInt32] = [0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C,
                            0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
    for value in values {
        guard let scalar = Unicode.Scalar(value) else {
            Issue.record("Invalid synthetic direction-control scalar")
            continue
        }
        let control = String(scalar)
        let line = StderrLogSink.formattedLine(
            level: .debug, category: "route" + control,
            message: "planner call model=" + control + "fixture round=7 outcome=failed-other"
        )
        let spelling = "\\u{\(String(value, radix: 16))}"
        #expect(line == "[debug] [route\(spelling)] planner call model=\(spelling)fixture round=7 outcome=failed-other\n")
        #expect(!line.unicodeScalars.contains { $0.value == value })
    }
}

@Test func stderrLogSinkRetainsOrdinaryRTLTextAndJoinControls() {
    // Letter characters, normal marks, ZWNJ (U+200C) and ZWJ (U+200D)
    // are not Bidi_Control.
    let natural = "Olá \u{05E9}\u{05DC}\u{05D5}\u{05DD} \u{0645}\u{0631}\u{062D}\u{0628}\u{0627} A\u{200C}B \u{1F469}\u{200D}\u{1F4BB}"
    let message = natural + " " + #"\u{202e}"# + " " + "\u{202e}" + " api_key=synthetic-fixture-key"
    let line = StderrLogSink.formattedLine(level: .debug, category: "route", message: message)
    let expected = "[debug] [route] " + natural + " " + #"\\u{202e} \u{202e} api_key=<redacted>"# + "\n"
    #expect(Array(line.utf8) == Array(expected.utf8))
    #expect(!line.contains("synthetic-fixture-key"))
}
