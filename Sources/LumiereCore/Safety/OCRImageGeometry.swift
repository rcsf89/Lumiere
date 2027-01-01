import Foundation

/// A malformed OCR adapter result is not proof of an image without sensitive
/// regions. Errors intentionally carry no text, coordinates or secret values.
public enum OCRImageGeometryError: Error, Equatable, Sendable {
    case regionLimitExceeded
    case textBudgetExceeded
    case invalidNormalizedRectangle
    case maskLimitExceeded
}

/// Pure validation for image-relative [0,1] OCR geometry. It never interprets
/// an OCR rectangle as a desktop/action coordinate or clips invalid evidence.
enum OCRImageGeometry {
    static let maximumRegions = 4_096
    static let maximumRegionUTF8Bytes = 16_384
    static let maximumUTF8Bytes = 1_048_576
    static let maximumMasks = 16_384

    static func validate(_ frame: Rect) throws {
        guard [frame.minX, frame.minY, frame.maxX, frame.maxY,
               frame.size.width, frame.size.height].allSatisfy(\.isFinite),
              frame.minX >= 0, frame.minY >= 0, frame.maxX <= 1, frame.maxY <= 1,
              frame.size.width > 0, frame.size.height > 0,
              frame.maxX > frame.minX, frame.maxY > frame.minY
        else { throw OCRImageGeometryError.invalidNormalizedRectangle }
    }

    /// Check the entire supplied batch before any text matching. Even a
    /// malformed nonsensitive region makes this coverage result untrustworthy.
    static func validate(_ regions: [RecognizedTextRegion]) throws {
        guard regions.count <= maximumRegions else { throw OCRImageGeometryError.regionLimitExceeded }
        var total = 0
        for region in regions {
            try validate(region.frame)
            let count = region.text.utf8.count
            let (next, overflow) = total.addingReportingOverflow(count)
            guard !overflow, count <= maximumRegionUTF8Bytes, next <= maximumUTF8Bytes
            else { throw OCRImageGeometryError.textBudgetExceeded }
            total = next
        }
    }

    /// Preserve all categories and each distinct footprint. Never choose
    /// one of two conflicting OCR strings for the same rectangle.
    static func uniqueMasks(_ masks: [RedactionMask]) throws -> [RedactionMask] {
        guard masks.count <= maximumMasks else { throw OCRImageGeometryError.maskLimitExceeded }
        var seen = Set<RedactionMask>()
        var unique: [RedactionMask] = []
        for mask in masks {
            try validate(mask.rect)
            if seen.insert(mask).inserted { unique.append(mask) }
        }
        return unique
    }
}

public extension ImageRedactionPlan {
    /// Platform painters must validate a constructed/decoded/mutated plan
    /// immediately before painting on the exact image it describes. Failure
    /// requires withholding that image, not using an empty or partial plan.
    /// Successful geometry is NOT a completeness or OCR-accuracy guarantee.
    func validatedMasks() throws -> [RedactionMask] {
        try OCRImageGeometry.uniqueMasks(masks)
    }
}
