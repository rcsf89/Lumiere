import Foundation
import Testing
import LumiereRuntime

@Suite("Offline synthetic pointing accuracy")
struct SyntheticVisionQATests {
    @Test func scoresAllFixturesWithoutRunningAModel() throws {
        let s = try SyntheticVisionQA.score(SyntheticVisionQA.exampleAnswers)
        #expect(s.expected == 3 && s.valid == 3 && s.hits == 2 && s.missing == 0 && s.outOfBounds == 0)
        #expect(s.medianErrorPixels == 3 && s.worstErrorPixels == 4)
        #expect(s.medianErrorDisplayPoints == 6 && s.worstErrorDisplayPoints == 8)
    }

    @Test func rasterAndKnownCentresAgree() throws {
        let centres = [(9, 12), (63, 49), (46, 36)]
        let cards = SyntheticVisionQA.cards()
        #expect(cards.count == centres.count)
        for (f, centre) in zip(cards, centres) {
            let prefix = Data("P5\n\(f.pixelWidth) \(f.pixelHeight)\n255\n".utf8)
            let data = try #require(Data(base64Encoded: f.imageBase64))
            #expect(data.starts(with: prefix))
            #expect(data.count == prefix.count + f.pixelWidth * f.pixelHeight)
            let white = (0..<(f.pixelWidth * f.pixelHeight)).filter { data[prefix.count + $0] == 255 }
            #expect(!white.isEmpty)
            let xs = white.map { $0 % f.pixelWidth }, ys = white.map { $0 / f.pixelWidth }
            let minX = try #require(xs.min()), maxX = try #require(xs.max())
            let minY = try #require(ys.min()), maxY = try #require(ys.max())
            #expect(maxX + minX == 2 * centre.0)
            #expect(maxY + minY == 2 * centre.1)
        }
    }

    @Test func rejectsForeignDuplicateAndInvalidPointsRatherThanImprovingAScore() throws {
        let extra = Data(#"{"id":"amber","x":9,"y":12,"image":"not-accepted"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SyntheticVisionQA.Answer.self, from: extra) }
        let a = SyntheticVisionQA.Answer(id: "amber", x: 96, y: 3)
        #expect(throws: SyntheticVisionQA.InvalidAnswers.self) { try SyntheticVisionQA.score([a, a]) }
        #expect(throws: SyntheticVisionQA.InvalidAnswers.self) {
            try SyntheticVisionQA.score([.init(id: "unknown", x: 0, y: 0)])
        }
        let s = try SyntheticVisionQA.score([a, .init(id: "birch", x: .nan, y: 0)])
        #expect(s.missing == 1 && s.outOfBounds == 2 && s.hits == 0 && s.valid == 0)
        #expect(s.worstErrorPixels == nil && s.medianErrorDisplayPoints == nil)
        let pair = try SyntheticVisionQA.score(Array(SyntheticVisionQA.exampleAnswers.prefix(2)))
        #expect(pair.valid == 2 && pair.missing == 1 && pair.medianErrorPixels == 1.5)
    }
}
