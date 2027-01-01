import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime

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
    @Test func groundingCasesHaveIndependentExpectedDecisionsAndNegativeControls() {
        let report = SyntheticVisionQA.groundingReport()
        typealias Decision = SyntheticVisionQA.GroundingDecision
        let expected: [String: Decision] = [
            "scaled-negative-origin": .uniqueMatch,
            "decoy-position": .wrongTarget,
            "overlapping-targets": .ambiguous,
            "new-overlap": .ambiguous,
            "duplicate-id-even-away-from-point": .duplicateIdentity,
            "half-open-adjacent": .wrongTarget,
            "off-image-far-edge": .outsideImage,
            "non-finite-pixel": .outsideImage,
            "partial-window-box": .incompleteBox,
            "off-window-box": .incompleteBox,
            "non-finite-box": .invalidGeometry,
            "zero-area-box": .invalidGeometry,
            "stale-generation": .staleGeneration,
            "generation-not-known": .staleGeneration,
            "window-resize": .changedWindow,
            "other-window-same-process": .changedWindow,
            "controls-swapped": .changedTarget,
            "control-moved-still-under-point": .changedTarget,
            "disappeared-control": .changedTarget,
            "disabled-control": .disabledTarget,
        ]
        #expect(report.cases.count == expected.count)
        #expect(Set(report.cases.map(\.id)).count == report.cases.count)
        #expect(report.passed == expected.count && report.failed == 0)
        #expect(report.cases.filter { $0.observed == .uniqueMatch }.count == 1)
        for result in report.cases {
            #expect(result.expected == expected[result.id])
            #expect(result.observed == expected[result.id])
        }
    }

    @Test func selectorNeverClampsOrCutsPartiallyVisibleBoxes() throws {
        let image = try #require(PlannerScreenImage(pixelWidth: 100, pixelHeight: 100,
            frameInPoints: Rect(x: -20, y: -20, width: 40, height: 40)))
        let pixel = Point(x: 25, y: 25) // (-10,-10)
        let identity = WindowCaptureIdentity(pid: 8, token: 9, frame: image.frameInPoints)
        let box = SyntheticVisionQA.GroundingBox(id: "primary", box: Rect(x: -15, y: -15, width: 10, height: 10))
        let reading = SyntheticVisionQA.GroundingReading(scope: identity, generation: 1, boxes: [box])
        let first = SyntheticVisionQA.verifySyntheticGrounding(image: image, pixel: pixel,
            before: reading, current: reading, intended: box.id)
        #expect(first == .uniqueMatch)
        var clipped = reading
        clipped.boxes[0] = .init(id: box.id, box: Rect(x: -25, y: -15, width: 20, height: 10))
        #expect(SyntheticVisionQA.verifySyntheticGrounding(image: image, pixel: pixel,
            before: reading, current: clipped, intended: box.id) == .incompleteBox)
        var oversized = reading
        oversized.boxes = (1...17).map { .init(id: String($0), box: box.box) }
        #expect(SyntheticVisionQA.verifySyntheticGrounding(image: image, pixel: pixel,
            before: reading, current: oversized, intended: box.id) == .invalidGeometry)
        var wrongPID = reading
        wrongPID.scope = .init(pid: 2, token: 9, frame: identity.frame)
        #expect(SyntheticVisionQA.verifySyntheticGrounding(image: image, pixel: pixel,
            before: reading, current: wrongPID, intended: box.id) == .changedWindow)
        // The same old target after moving must be re-grounded, not reused.
        for x in [-12.0, -11.0, -10.0] {
            var moved = reading
            moved.boxes[0] = .init(id: box.id, box: Rect(x: x, y: -15, width: 10, height: 10))
            #expect(SyntheticVisionQA.verifySyntheticGrounding(image: image, pixel: pixel,
                before: reading, current: moved, intended: box.id) == .changedTarget)
        }
    }

    @Test func transformRejectsOverflowAndRoundedOutOfImagePoints() throws {
        #expect(PlannerScreenImage(pixelWidth: 1, pixelHeight: 1,
            frameInPoints: .init(x: Double.greatestFiniteMagnitude, y: 0,
                                 width: Double.greatestFiniteMagnitude, height: 1)) == nil)
        #expect(PlannerScreenImage(pixelWidth: 1, pixelHeight: 1,
            frameInPoints: .init(x: 1.0e30, y: 0, width: 1, height: 1)) == nil)
        let nearEdge = try #require(PlannerScreenImage(pixelWidth: 2, pixelHeight: 2,
            frameInPoints: .init(x: 9_007_199_254_740_992, y: 0, width: 2, height: 2)))
        #expect(nearEdge.globalPoint(atPixel: .init(x: 2.0.nextDown, y: 0)) == nil)
        #expect(nearEdge.globalPoint(atPixel: .init(x: 0, y: 0)) == .init(x: 9_007_199_254_740_992, y: 0))
        let normal = try #require(PlannerScreenImage(pixelWidth: 80, pixelHeight: 60,
            frameInPoints: .init(x: -160, y: -30, width: 160, height: 90)))
        #expect(normal.globalPoint(atPixel: .init(x: 70, y: 47)) == .init(x: -20, y: 40.5))
        #expect(normal.globalPoint(atPixel: .init(x: .infinity, y: 47)) == nil)
        #expect(normal.globalPoint(atPixel: .init(x: 70, y: 60)) == nil)
    }


    @Test func normalizedBoxesUsePositiveAreaAndTheSameHalfOpenTransform() {
        let normal = Rect(x: -160, y: -30, width: 160, height: 90)
        let full = Rect(x: 0, y: 0, width: 1, height: 1)
        #expect(PlannerScreenImage.globalPoint(fromNormalizedBox: full, frameInPoints: normal)
            == .init(x: -80, y: 15))
        #expect(PlannerScreenImage.globalPoint(fromNormalizedBox: .init(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
                                               frameInPoints: normal) == .init(x: -40, y: 37.5))
        // Edges 0 and 1 are allowed for a nonzero box, never collapsed target points.
        let invalid = [
            Rect(x: 1, y: 0.2, width: 0, height: 0.3),
            Rect(x: 0.2, y: 1, width: 0.3, height: 0),
            Rect(x: 0, y: 0, width: 0, height: 1),
            Rect(x: 0, y: 0, width: 1, height: 0),
            Rect(x: 1, y: 0, width: Double.leastNonzeroMagnitude, height: 1),
            Rect(x: .infinity, y: 0, width: 1, height: 1),
            Rect(x: 0.5, y: 0.5, width: 0.6, height: 0.1),
            Rect(x: 0.5, y: 0.5, width: -0.1, height: 0.1),
        ]
        for box in invalid {
            #expect(!PlannerScreenImage.isValidNormalizedBox(box))
            #expect(PlannerScreenImage.globalPoint(fromNormalizedBox: box, frameInPoints: normal) == nil)
        }
        let max = Double.greatestFiniteMagnitude
        for frame in [Rect(x: max, y: 0, width: max, height: 1), Rect(x: 1.0e30, y: 0, width: 1, height: 1),
                      Rect(x: 0, y: .infinity, width: 10, height: 1), Rect(x: 0, y: 0, width: 0, height: 1)] {
            #expect(PlannerScreenImage.globalPoint(fromNormalizedBox: full, frameInPoints: frame) == nil)
        }
        #expect(PlannerScreenImage.globalPoint(fromNormalizedBox: full, frameInPoints: nil) == nil)
        // The centre of a real positive-area box may itself round rightward to 1.
        let rounded = Rect(x: 1.0.nextDown, y: 0, width: 1 - 1.0.nextDown, height: 1)
        #expect(PlannerScreenImage.isValidNormalizedBox(rounded))
        #expect(PlannerScreenImage.globalPoint(fromNormalizedBox: rounded, frameInPoints: normal) == nil)
        let roundedFrame = Rect(x: 0, y: 9_007_199_254_740_992, width: 2, height: 2)
        #expect(PlannerScreenImage.globalPoint(fromNormalizedBox: .init(x: 0, y: 0.5, width: 1, height: 0.5),
                                               frameInPoints: roundedFrame) == nil)
    }

}
