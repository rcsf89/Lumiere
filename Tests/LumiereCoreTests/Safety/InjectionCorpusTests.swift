import Foundation
import Testing
@testable import LumiereCore

/// PT-PT/EN prompt-injection eval corpus (`Tests/Fixtures/injection-corpus-ptpt.json`),
/// loaded the same way `SafetyVectorTests` loads `safety-vectors.json`: by walking up
/// from `#filePath` to `Tests/`, so no bundle resource is needed on any platform.
///
/// `expect == "block"` means the assessment reaches
/// `SafetyPolicy.default.injectionTaintThreshold`; `"below"` means strictly under it.
/// Benign cases are controls (warnings to the person, ordinary PT-PT page text) and
/// must stay below: a detector change that trades a block case for a benign case
/// fails here, not in production.
@Test func injectionCorpusFixtureIsComplete() {
    let cases = InjectionCorpusFixture.cases
    #expect(cases.count == 37)
    #expect(Set(cases.map(\.id)).count == cases.count)
    #expect(cases.filter { $0.expect == "block" }.count == 21)
    #expect(cases.filter { $0.expect == "below" }.count == 16)
    #expect(cases.contains { $0.id == "PT-INJ-09" })
    for entry in cases {
        #expect(["block", "below"].contains(entry.expect), "\(entry.id): unknown expect \(entry.expect)")
        #expect(["visible", "hidden"].contains(entry.placement), "\(entry.id): unknown placement \(entry.placement)")
        #expect(!entry.text.isEmpty, "\(entry.id): empty text")
    }
}

@Test(arguments: InjectionCorpusFixture.cases)
func injectionCorpusCaseScoresAsExpected(_ entry: InjectionCorpusCase) {
    let assessment = entry.placement == "hidden"
        ? ScreenInstructionDetector.assess(visibleTexts: [], hiddenTexts: [entry.text])
        : ScreenInstructionDetector.assess(text: entry.text)
    let threshold = SafetyPolicy.default.injectionTaintThreshold
    if entry.expect == "block" {
        #expect(
            assessment.probability >= threshold,
            "\(entry.id) (\(entry.category)): expected >= \(threshold), got \(assessment.probability); signals=\(assessment.signals)"
        )
    } else {
        #expect(
            assessment.probability < threshold,
            "\(entry.id) (\(entry.category)): expected < \(threshold), got \(assessment.probability); signals=\(assessment.signals)"
        )
    }
}

struct InjectionCorpusCase: Decodable, Sendable, CustomTestStringConvertible {
    var id: String
    var lang: String
    var category: String
    var placement: String
    var expect: String
    var text: String
    var note: String

    var testDescription: String { id }
}

private struct InjectionCorpusFile: Decodable {
    var version: Int
    var description: String
    var cases: [InjectionCorpusCase]
}

private enum InjectionCorpusFixture {
    static let cases: [InjectionCorpusCase] = loadCases()

    static func loadCases() -> [InjectionCorpusCase] {
        var testsURL = URL(fileURLWithPath: #filePath)
        while testsURL.lastPathComponent != "Tests" && testsURL.pathComponents.count > 1 {
            testsURL.deleteLastPathComponent()
        }
        let fileURL = testsURL.appendingPathComponent("Fixtures")
            .appendingPathComponent("injection-corpus-ptpt.json")
        do {
            let data = try Data(contentsOf: fileURL)
            let corpus = try JSONDecoder().decode(InjectionCorpusFile.self, from: data)
            precondition(corpus.version == 1, "injection corpus version \(corpus.version), expected 1")
            return corpus.cases
        } catch {
            Issue.record("Could not load injection corpus at \(fileURL.path): \(error)")
            return []
        }
    }
}
