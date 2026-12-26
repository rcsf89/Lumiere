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
