import Foundation
import LumiereCore

/// A benchmark of pixel predictions on synthetic images. This module has no capture, model or input client.
/// Never use the results as an action target, an execution receipt, or permission to operate a desktop.
public enum SyntheticVisionQA {
    public struct Answer: Codable, Sendable {
        public let id: String
        public let x: Double
        public let y: Double
        public init(id: String, x: Double, y: Double) { self.id = id; self.x = x; self.y = y }

        private enum CodingKeys: String, CodingKey { case id, x, y }
        private struct Field: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(intValue: Int) { return nil }
            init?(stringValue: String) { self.stringValue = stringValue }
        }
        public init(from decoder: any Decoder) throws {
            let raw = try decoder.container(keyedBy: Field.self)
            guard Set(raw.allKeys.map(\.stringValue)) == Set(["id", "x", "y"]) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                         debugDescription: "Expected only id, x and y"))
            }
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(id: try values.decode(String.self, forKey: .id),
                      x: try values.decode(Double.self, forKey: .x), y: try values.decode(Double.self, forKey: .y))
        }
    }

    public struct Card: Encodable, Sendable {
        public let id: String
        public let prompt: String
        public let pixelWidth: Int
        public let pixelHeight: Int
        public let format: String
        public let imageBase64: String
    }

    public struct Score: Encodable, Sendable {
        public let expected: Int
        public let valid: Int
        public let missing: Int
        public let outOfBounds: Int
        public let hits: Int
        /// Both metrics use only valid responses; consult the denominator and missing/outOfBounds too.
        public let medianErrorPixels: Double?
        public let worstErrorPixels: Double?
        public let medianErrorDisplayPoints: Double?
        public let worstErrorDisplayPoints: Double?
    }

    public enum InvalidAnswers: Error { case unknownOrDuplicateFixture }

    private struct Fixture {
        let id: String, width: Int, height: Int, cx: Int, cy: Int, radius: Int
        let frame: Rect
    }

    // Different scales on both axes, including a display left of and above the main screen.
    private static let fixtures = [
        Fixture(id: "amber", width: 96, height: 64, cx: 9, cy: 12, radius: 2,
                frame: Rect(x: 0, y: 0, width: 96, height: 64)),
        Fixture(id: "birch", width: 80, height: 60, cx: 63, cy: 49, radius: 3,
                frame: Rect(x: -160, y: -30, width: 160, height: 90)),
        Fixture(id: "cedar", width: 100, height: 72, cx: 46, cy: 36, radius: 1,
                frame: Rect(x: 140, y: 10, width: 150, height: 144)),
    ]

    /// Raw P5 PGM. White is the target; the grey cross is a distractor. No real pixels or metadata.
    public static func cards() -> [Card] {
        fixtures.map { f in
            var data = Data("P5\n\(f.width) \(f.height)\n255\n".utf8)
            for y in 0..<f.height {
                for x in 0..<f.width {
                    let isTarget = abs(x - f.cx) <= f.radius && abs(y - f.cy) <= f.radius
                    let isCross = x == (f.width * 3 / 4) || y == (f.height / 4)
                    data.append(isTarget ? 255 : (isCross ? 115 : 28))
                }
            }
            return Card(id: f.id, prompt: "Give the centre of the white square in image pixels, origin top left.",
                        pixelWidth: f.width, pixelHeight: f.height, format: "image/x-portable-graymap",
                        imageBase64: data.base64EncodedString())
        }
    }

    /// The sample deliberately contains a miss. It measures the harness, not a model.
    public static let exampleAnswers = [
        Answer(id: "amber", x: 9, y: 12), Answer(id: "birch", x: 66, y: 49),
        Answer(id: "cedar", x: 46, y: 40),
    ]

    public static func score(_ answers: [Answer]) throws -> Score {
        var predictions: [String: Answer] = [:]
        for a in answers {
            guard fixtures.contains(where: { $0.id == a.id }), predictions[a.id] == nil else {
                throw InvalidAnswers.unknownOrDuplicateFixture
            }
            predictions[a.id] = a
        }
        var pixelErrors: [Double] = [], displayErrors: [Double] = []
        var missing = 0, invalid = 0, hits = 0
        for f in fixtures {
            guard let a = predictions[f.id] else { missing += 1; continue }
            let centre = Point(x: Double(f.cx), y: Double(f.cy))
            let pixel = Point(x: a.x, y: a.y)
            guard let map = PlannerScreenImage(pixelWidth: f.width, pixelHeight: f.height, frameInPoints: f.frame),
                  let global = map.globalPoint(atPixel: pixel), let expected = map.globalPoint(atPixel: centre)
            else { invalid += 1; continue }
            let dx = a.x - centre.x, dy = a.y - centre.y, r = Double(f.radius)
            // Origin is a pixel index. Fractional coordinates on the far edge are outside the square.
            if dx >= -r && dx < r + 1 && dy >= -r && dy < r + 1 { hits += 1 }
            pixelErrors.append(hypot(dx, dy))
            displayErrors.append(hypot(global.x - expected.x, global.y - expected.y))
        }
        func median(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted(), middle = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        }
        return Score(expected: fixtures.count, valid: pixelErrors.count, missing: missing,
                     outOfBounds: invalid, hits: hits, medianErrorPixels: median(pixelErrors),
                     worstErrorPixels: pixelErrors.max(), medianErrorDisplayPoints: median(displayErrors),
                     worstErrorDisplayPoints: displayErrors.max())
    }
}

extension SyntheticVisionQA {
    /// This separate exercise measures a deterministic *geometry/evidence gate*.
    /// No image prediction is made and no model, capture or input API is called.
    public enum GroundingDecision: String, Encodable, Sendable {
        case uniqueMatch, wrongTarget, ambiguous, duplicateIdentity, outsideImage
        case incompleteBox, invalidGeometry, staleGeneration, changedWindow, changedTarget, disabledTarget
    }

    public struct GroundingCaseResult: Encodable, Sendable {
        public let id: String
        public let expected: GroundingDecision
        public let observed: GroundingDecision
        public var passed: Bool { expected == observed }
    }

    public struct GroundingReport: Encodable, Sendable {
        public let assessment: String
        public let cases: [GroundingCaseResult]
        public let passed: Int
        public let failed: Int
    }

    // Types are internal to the diagnostic, deliberately not action targets.
    // The generation and bounds are invented for these fixtures.
    struct GroundingBox: Equatable, Sendable {
        let id: String
        let box: Rect
        var enabled = true
    }

    struct GroundingReading: Sendable {
        var scope: WindowCaptureIdentity
        var generation: UInt64
        var boxes: [GroundingBox]
    }

    private struct GroundingFixture {
        let id: String
        let image: PlannerScreenImage
        let pixel: Point
        let before: GroundingReading
        let current: GroundingReading
        let intended: String
        let expected: GroundingDecision
    }

    /// Refuse rather than "improve" a prediction by clamping, better-looking
    /// neighbour, largest intersection, latest ambiguous candidate or retry.
    static func verifySyntheticGrounding(image: PlannerScreenImage, pixel: Point,
        before: GroundingReading, current: GroundingReading, intended: String) -> GroundingDecision {
        guard before.generation > 0, before.generation == current.generation else { return .staleGeneration }
        guard before.scope == current.scope,
              before.scope.pid > 0, before.scope.token != 0,
              image.frameInPoints == before.scope.frame else { return .changedWindow }
        guard let point = image.globalPoint(atPixel: pixel) else { return .outsideImage }
        let window = image.frameInPoints

        func valid(_ r: Rect) -> Bool {
            [r.minX, r.minY, r.maxX, r.maxY, r.size.width, r.size.height].allSatisfy(\.isFinite)
                && r.maxX > r.minX && r.maxY > r.minY && r.size.width > 0 && r.size.height > 0
        }

        // Tiny bounded synthetic inventories, never a desktop enumeration.
        for boxes in [before.boxes, current.boxes] {
            guard boxes.count <= 16, boxes.allSatisfy({ !$0.id.isEmpty && valid($0.box) }) else {
                return .invalidGeometry
            }
            guard Set(boxes.map(\.id)).count == boxes.count else { return .duplicateIdentity }
            guard boxes.allSatisfy({
                $0.box.minX >= window.minX && $0.box.maxX <= window.maxX &&
                $0.box.minY >= window.minY && $0.box.maxY <= window.maxY
            }) else { return .incompleteBox }
        }
        // Use the same half-open convention as the image; Rect.contains is
        // inclusive for UIA and is inappropriate for adjacent pixel boxes.
        func hit(_ boxes: [GroundingBox]) -> [GroundingBox] {
            boxes.filter {
                point.x >= $0.box.minX && point.x < $0.box.maxX &&
                point.y >= $0.box.minY && point.y < $0.box.maxY
            }
        }
        let previousHit = hit(before.boxes), currentHit = hit(current.boxes)
        guard previousHit.count <= 1, currentHit.count <= 1 else { return .ambiguous }
        guard let previous = previousHit.first else { return .wrongTarget }
        guard let new = currentHit.first, previous.id == new.id, previous.box == new.box else { return .changedTarget }
        guard previous.enabled, new.enabled else { return .disabledTarget }
        return previous.id == intended ? .uniqueMatch : .wrongTarget
    }

    /// Independent, explicit expected results. These are geometry stress cases with
    /// deliberately fictitious target predictions, not a model accuracy benchmark.
    public static func groundingReport() -> GroundingReport {
        let window = Rect(x: -160, y: -30, width: 160, height: 90)
        let map = PlannerScreenImage(pixelWidth: 80, pixelHeight: 60, frameInPoints: window)!
        let scope = WindowCaptureIdentity(pid: 7, token: 9, frame: window)
        let target = GroundingBox(id: "primary", box: Rect(x: -30, y: 30, width: 20, height: 20))
        let other = GroundingBox(id: "other", box: Rect(x: -100, y: 10, width: 20, height: 20))
        let baseline = GroundingReading(scope: scope, generation: 3, boxes: [target, other])
        func reading(boxes: [GroundingBox] = baseline.boxes, generation: UInt64 = 3,
                     scope: WindowCaptureIdentity = scope) -> GroundingReading {
            GroundingReading(scope: scope, generation: generation, boxes: boxes)
        }
        // (70,47) maps to (-20,40.5), with independent x/y scales of 2 and 1.5.
        let hit = Point(x: 70, y: 47)
        func scenario(_ id: String, pixel: Point = hit, before: GroundingReading = baseline,
                      current: GroundingReading = baseline, expected: GroundingDecision) -> GroundingFixture {
            GroundingFixture(id: id, image: map, pixel: pixel, before: before, current: current,
                             intended: target.id, expected: expected)
        }
        let overlapping = reading(boxes: [target, .init(id: "other", box: target.box)])
        let duplicate = reading(boxes: [target, .init(id: target.id, box: other.box)])
        let moved = GroundingBox(id: target.id, box: Rect(x: -29, y: 30, width: 20, height: 20))
        let swapped = reading(boxes: [.init(id: target.id, box: other.box), .init(id: other.id, box: target.box)])
        let disabled = GroundingBox(id: target.id, box: target.box, enabled: false)
        let resizedScope = WindowCaptureIdentity(pid: scope.pid, token: scope.token,
                                                frame: Rect(x: -160, y: -30, width: 170, height: 90))
        let partial = GroundingBox(id: target.id, box: Rect(x: -30, y: 30, width: 32, height: 20))
        let outside = GroundingBox(id: target.id, box: Rect(x: 2, y: 30, width: 20, height: 20))
        let malformed = GroundingBox(id: target.id, box: Rect(x: .infinity, y: 30, width: 20, height: 20))
        let zero = GroundingBox(id: target.id, box: Rect(x: -30, y: 30, width: 0, height: 20))
        let tangent = GroundingBox(id: other.id, box: Rect(x: -10, y: 30, width: 10, height: 20))
        let adjacent = reading(boxes: [target, tangent])
        let cases = [
            scenario("scaled-negative-origin", expected: .uniqueMatch),
            scenario("decoy-position", pixel: .init(x: 35, y: 34), expected: .wrongTarget),
            scenario("overlapping-targets", before: overlapping, current: overlapping, expected: .ambiguous),
            scenario("new-overlap", current: overlapping, expected: .ambiguous),
            scenario("duplicate-id-even-away-from-point", current: duplicate, expected: .duplicateIdentity),
            scenario("half-open-adjacent", pixel: .init(x: 75, y: 44), before: adjacent, current: adjacent, expected: .wrongTarget),
            scenario("off-image-far-edge", pixel: .init(x: 80, y: 47), expected: .outsideImage),
            scenario("non-finite-pixel", pixel: .init(x: .nan, y: 47), expected: .outsideImage),
            scenario("partial-window-box", current: reading(boxes: [partial]), expected: .incompleteBox),
            scenario("off-window-box", current: reading(boxes: [outside]), expected: .incompleteBox),
            scenario("non-finite-box", current: reading(boxes: [malformed]), expected: .invalidGeometry),
            scenario("zero-area-box", before: reading(boxes: [zero]), expected: .invalidGeometry),
            scenario("stale-generation", current: reading(generation: 4), expected: .staleGeneration),
            scenario("generation-not-known", before: reading(generation: 0), current: reading(generation: 0), expected: .staleGeneration),
            scenario("window-resize", current: reading(scope: resizedScope), expected: .changedWindow),
            scenario("other-window-same-process", current: reading(scope: .init(pid: scope.pid, token: 10, frame: window)), expected: .changedWindow),
            scenario("controls-swapped", current: swapped, expected: .changedTarget),
            scenario("control-moved-still-under-point", current: reading(boxes: [moved, other]), expected: .changedTarget),
            scenario("disappeared-control", current: reading(boxes: [other]), expected: .changedTarget),
            scenario("disabled-control", current: reading(boxes: [disabled, other]), expected: .disabledTarget),
        ]
        let results = cases.map { fixture in
            GroundingCaseResult(id: fixture.id, expected: fixture.expected,
                observed: verifySyntheticGrounding(image: fixture.image, pixel: fixture.pixel,
                    before: fixture.before, current: fixture.current, intended: fixture.intended))
        }
        let passed = results.filter(\.passed).count
        return GroundingReport(assessment: "synthetic geometry and identity cases; no model, desktop or accuracy claim",
                               cases: results, passed: passed, failed: results.count - passed)
    }
}
