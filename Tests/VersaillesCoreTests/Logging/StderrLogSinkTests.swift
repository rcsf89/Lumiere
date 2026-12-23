import Foundation
import Testing
@testable import VersaillesCore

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