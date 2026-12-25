import Foundation
import Testing
@testable import LumiereCore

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
