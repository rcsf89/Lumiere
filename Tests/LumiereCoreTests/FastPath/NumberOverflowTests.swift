import Foundation
import Testing
@testable import LumiereCore

@Suite("R11 exact number normalization and media time overflow")
struct NumberOverflowTests {
    @Test func ordinaryNumberCompoundsAreUnchanged() {
        #expect(TextNormalizer.normalize("Vinte e um") == "20 e um")
        #expect(TextNormalizer.normalize("trinta e dois") == "32")
        #expect(TextNormalizer.normalizeNumberWords("three thousand") == "3000")
        #expect(TextNormalizer.normalizeNumberWords("2 hundred and 3") == "200 3")
        #expect(TextNormalizer.normalizeNumberWords("cem") == "100")
        let safe = Int.max / 1000
        #expect(TextNormalizer.normalizeNumberWords("\(safe) thousand") == String(safe * 1000))
        #expect(TextNormalizer.normalizeNumberWords("label thousand and two") == "label thousand and 2")
    }

    @Test func unrepresentableCompoundPreservesItsEntireInputWithoutTrapOrPartialRewrite() {
        for text in ["\(Int.max) thousand", "\(Int.max) hundred and one",
                     "\(Int.min) hundred", "\(Int.max)0 thousand and two",
                     "one thousand thousand thousand thousand thousand thousand thousand thousand",
                     "two and \(Int.max) thousand and three"] {
            #expect(TextNormalizer.normalizeNumberWords(text) == text)
        }
        let attempted = "go to \(Int.max) thousand and one"
        #expect(TextNormalizer.normalize(attempted) == attempted)
    }

    private func twoDigits(_ n: Int) -> String {
        n < 10 ? "0\(n)" : String(n)
    }

    @Test func ordinaryMediaMomentsAndExactIntegerBoundaryRemainExact() {
        #expect(MediaCommands.intent(words: ["go", "to", "1", "30"]) == .seekTo(seconds: 90))
        #expect(MediaCommands.intent(words: ["go", "to", "1", "02", "03"]) == .seekTo(seconds: 3723))
        #expect(MediaCommands.intent(words: ["vai", "para", "o", "minuto", "2", "e", "15"]) == .seekTo(seconds: 135))
        #expect(MediaCommands.intent(words: ["pula", "10", "segundos"]) == .skip(seconds: 10))
        let minute = Int.max / 60
        let second = Int.max % 60
        #expect(MediaCommands.intent(words: ["go", "to", String(minute), twoDigits(second)]) == .seekTo(seconds: Int.max))
        let hour = Int.max / 3600, rest = Int.max % 3600
        #expect(MediaCommands.intent(words: ["go", "to", String(hour), twoDigits(rest / 60), twoDigits(rest % 60)]) == .seekTo(seconds: Int.max))
    }

    @Test func everyUnrepresentableAbsoluteMediaTimeIsNotASeek() {
        let huge = String(Int.max)
        let minute = Int.max / 60
        let second = Int.max % 60
        let hour = Int.max / 3600, rest = Int.max % 3600
        let malformed = [
            ["go", "to", huge, "00"], ["go", "to", huge, "00", "00"],
            ["vai", "para", "o", "minuto", huge],
            ["go", "to", String(minute + 1), "00"],
            ["go", "to", String(minute), twoDigits(second + 1)],
            ["go", "to", String(hour), twoDigits(rest / 60), twoDigits(rest % 60 + 1)],
            ["go", "to", "minute", String(minute), "and", String(second + 1)],
            ["go", "to", huge + "0", "00"]
        ]
        for words in malformed {
            #expect(MediaCommands.intent(words: words) == nil)
            let now = Date()
            let typed = Transcript(id: UUID(), text: words.joined(separator: " "), isFinal: true,
                                   locale: "en", startedAt: now, updatedAt: now,
                                   providerID: FastPathEngine.typedProviderID, origin: .typed)
            let decision = FastPathEngine().evaluate(transcript: typed, sessionOpen: true,
                                                     snapshot: nil, lastActionLine: nil)
            #expect(decision.intent == nil && decision.actions.isEmpty)
        }
    }
}
