import LumiereCore

/// The screen image a planner request carried, and the part of the screen it shows.
///
/// The text model sees the screen only in this image, so an `X,Y` it writes is a pixel of the image, never a
/// point of the screen. This is the single place where such a pixel becomes a global point (contratos.md §1); the
/// decision model's normalized boxes reuse this transform over a one-unit image.
///
/// Both sides must come from the same observation. The scale is the frame's size over the image's, per axis, so a
/// Retina display, a reduced image, a display left of or above the main one (negative origin) and an image of one
/// window need no case of their own.
public struct PlannerScreenImage: Hashable, Sendable {
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// Global display points the image covers (`ScreenFrame.frameInPoints`).
    public let frameInPoints: Rect

    /// Nil when a pixel of this image cannot be placed on the screen: a side with no size, or not finite.
    public init?(pixelWidth: Int, pixelHeight: Int, frameInPoints: Rect) {
        guard pixelWidth > 0, pixelHeight > 0,
              frameInPoints.origin.x.isFinite, frameInPoints.origin.y.isFinite,
              frameInPoints.size.width.isFinite, frameInPoints.size.height.isFinite,
              frameInPoints.size.width > 0, frameInPoints.size.height > 0,
              frameInPoints.maxX.isFinite, frameInPoints.maxY.isFinite,
              frameInPoints.maxX > frameInPoints.minX, frameInPoints.maxY > frameInPoints.minY
        else { return nil }
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frameInPoints = frameInPoints
    }

    /// The global point shown at `pixel`; nil when `pixel` is not in the image. The far edges are out: they are the
    /// first point of whatever lies beyond the frame, which may be another display.
    public func globalPoint(atPixel pixel: Point) -> Point? {
        guard pixel.x >= 0, pixel.y >= 0, pixel.x < Double(pixelWidth), pixel.y < Double(pixelHeight) else { return nil }
        let mapped = Point(
            x: frameInPoints.minX + pixel.x / Double(pixelWidth) * frameInPoints.size.width,
            y: frameInPoints.minY + pixel.y / Double(pixelHeight) * frameInPoints.size.height
        )
        // Even finite input coordinates can round to the excluded far edge.
        // Never clip or clamp that result into an actionable coordinate.
        guard mapped.x.isFinite, mapped.y.isFinite, mapped.x >= frameInPoints.minX, mapped.x < frameInPoints.maxX,
              mapped.y >= frameInPoints.minY, mapped.y < frameInPoints.maxY else { return nil }
        return mapped
    }

    /// Normalized target boxes specify a visible area, not an isolated point.
    /// Both 0 and 1 are legal edges of positive-area boxes. The chosen centre
    /// must still lie strictly inside the same half-open image footprint.
    static func isValidNormalizedBox(_ rect: Rect) -> Bool {
        let edges = [rect.minX, rect.minY, rect.maxX, rect.maxY]
        return edges.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 }
            && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.size.width > 0 && rect.size.height > 0
            && rect.maxX > rect.minX && rect.maxY > rect.minY
    }

    /// The one-unit image maps normalized model boxes using the same overflow,
    /// collapsed-scale and excluded-edge checks as planner image pixels.
    static func globalPoint(fromNormalizedBox rect: Rect, frameInPoints: Rect?) -> Point? {
        guard let frameInPoints, isValidNormalizedBox(rect),
              let image = PlannerScreenImage(pixelWidth: 1, pixelHeight: 1, frameInPoints: frameInPoints)
        else { return nil }
        return image.globalPoint(atPixel: rect.center)
    }

}
