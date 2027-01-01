import Foundation
import Testing
@testable import LumiereCore

@Suite("Offline OCR mask geometry, no recognizer or image")
struct OCRImageGeometryTests {
    private let frame = Rect(x: 0.125, y: 0.25, width: 0.25, height: 0.125)
    private func redactor() -> PrivacyRedactor {
        var config = PrivacyRedactionConfiguration.default
        config.strictMode = true
        config.additionalSensitiveTerms = ["artificial-private-marker"]
        return PrivacyRedactor(configuration: config)
    }

    @Test func validEdgesAndDistinctCategoriesRemainAndDuplicateMasksAppearOnce() throws {
        let repeated = RecognizedTextRegion(text: "contact fixture@example.invalid", frame: frame)
        let conflicting = RecognizedTextRegion(text: "artificial-private-marker", frame: frame)
        let otherFrame = Rect(x: 0.75, y: 0.75, width: 0.25, height: 0.25)
        let duplicateElsewhere = RecognizedTextRegion(text: repeated.text, frame: otherFrame)
        let plan = try redactor().planImageRedactions([repeated, repeated, conflicting,
            .init(text: "synthetic benign", frame: frame), duplicateElsewhere, conflicting, duplicateElsewhere])
        #expect(plan.masks == [
            RedactionMask(rect: frame, category: .emailAddress),
            RedactionMask(rect: frame, category: .userDefined),
            RedactionMask(rect: otherFrame, category: .emailAddress),
        ])
        #expect(try plan.validatedMasks() == plan.masks)
        let full = try redactor().planImageRedactions([.init(text: "artificial-private-marker",
            frame: Rect(x: 0,y: 0,width: 1,height: 1))])
        #expect(full.masks.count == 1 && full.masks[0].rect == Rect(x: 0,y: 0,width: 1,height: 1))
    }

    @Test func invalidGeometryRefusesEntireBatchEvenIfItsTextIsApparentlyBenign() {
        let good = RecognizedTextRegion(text: "artificial-private-marker", frame: frame)
        let invalid = [
            Rect(x: .nan, y: 0, width: 0.2, height: 0.2),
            Rect(x: 0, y: .infinity, width: 0.2, height: 0.2),
            Rect(x: 0, y: 0, width: .infinity, height: 0.1),
            Rect(x: Double.greatestFiniteMagnitude,y: 0,width: Double.greatestFiniteMagnitude,height: 1),
            Rect(x: -0.01,y: 0,width: 0.2,height: 0.2),
            Rect(x: 0,y: -0.01,width: 0.2,height: 0.2),
            Rect(x: 0.91,y: 0,width: 0.1,height: 0.2),
            Rect(x: 0,y: 0.91,width: 0.2,height: 0.1),
            Rect(x: 0,y: 0,width: 0,height: 1),
            Rect(x: 0,y: 0,width: 1,height: 0),
            Rect(x: 0.5,y: 0,width: .leastNonzeroMagnitude,height: 0.1),
            Rect(x: 0,y: 0.5,width: 0.1,height: .leastNonzeroMagnitude),
            Rect(x: 0.5,y: 0.5,width: -0.1,height: 0.1),
        ]
        for frame in invalid {
            for text in ["ordinary text","artificial-private-marker"] {
                #expect(throws: OCRImageGeometryError.invalidNormalizedRectangle) {
                    try redactor().planImageRedactions([good,.init(text: text,frame: frame)])
                }
            }
        }
    }

    @Test func regionAndUtf8BudgetsRefuseRatherThanSilentlyTruncate() {
        let region = RecognizedTextRegion(text: "artificial-private-marker", frame: frame)
        #expect(throws: OCRImageGeometryError.regionLimitExceeded) {
            try redactor().planImageRedactions(Array(repeating: region,count: OCRImageGeometry.maximumRegions+1))
        }
        // Count UTF-8 bytes, not Unicode scalar count.
        let long = RecognizedTextRegion(text: String(repeating: "界",count: 6_000),frame: frame)
        #expect(throws: OCRImageGeometryError.textBudgetExceeded) {
            try redactor().planImageRedactions([long])
        }
        let bounded = RecognizedTextRegion(text: String(repeating: "x",count: OCRImageGeometry.maximumRegionUTF8Bytes),frame: frame)
        #expect(throws: OCRImageGeometryError.textBudgetExceeded) {
            try redactor().planImageRedactions(Array(repeating: bounded,count: OCRImageGeometry.maximumUTF8Bytes/OCRImageGeometry.maximumRegionUTF8Bytes+1))
        }
    }

    @Test func constructedOrDecodedPlansStillRequireValidationAtUse() throws {
        let good = RedactionMask(rect: frame,category: .apiKey)
        let bad = RedactionMask(rect: Rect(x: -1,y: 0,width: 0.25,height: 0.25),category: .emailAddress)
        let forged = ImageRedactionPlan(masks: [good,bad])
        #expect(throws: OCRImageGeometryError.invalidNormalizedRectangle) { try forged.validatedMasks() }
        let decoded = try JSONDecoder().decode(ImageRedactionPlan.self,from: JSONEncoder().encode(forged))
        #expect(throws: OCRImageGeometryError.invalidNormalizedRectangle) { try decoded.validatedMasks() }
        let duplicate = ImageRedactionPlan(masks: [good,good])
        #expect(try duplicate.validatedMasks() == [good])
        let oversized = ImageRedactionPlan(masks: Array(repeating: good,count: OCRImageGeometry.maximumMasks+1))
        #expect(throws: OCRImageGeometryError.maskLimitExceeded) { try oversized.validatedMasks() }
    }

    @Test func emptySuccessfulRegionListIsOnlyGeometryAndNotCapturePermission() throws {
        let plan = try redactor().planImageRedactions([])
        #expect(plan.masks.isEmpty)
        #expect(try plan.validatedMasks().isEmpty)
        // No API in this pure helper captures a picture or claims OCR success.
    }
}
