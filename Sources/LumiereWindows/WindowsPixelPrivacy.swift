import Foundation
import LumiereCore

/// Raw RGBA pixels and UIA bounds are in physical screen coordinates. A native
/// footprint is an exact integer lattice, NOT a DIP approximation. The real
/// desktop must separately establish that its DPI awareness agrees with UIA.
struct WindowsPixelFootprint: Equatable, Sendable {
    let originX: Int32
    let originY: Int32
    let width: Int
    let height: Int
    let byteCount: Int
    // Bounding actual capture buffers also keeps Win32/WIC stride and
    // byte counts within the native 32-bit signed/unsigned arithmetic used
    // by the encoder. Pure geometry can still represent larger rectangles.
    var fitsNativeCaptureBudget: Bool { byteCount <= 256 * 1024 * 1024 }

    init?(width: Int, height: Int, originX: Int32, originY: Int32) {
        guard width > 0, height > 0, Int32(exactly: width) != nil, Int32(exactly: height) != nil else { return nil }
        let (pixels, pixelOverflow) = width.multipliedReportingOverflow(by: height)
        let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 4)
        guard !pixelOverflow, !byteOverflow, bytes > 0 else { return nil }
        self.originX = originX; self.originY = originY
        self.width = width; self.height = height; byteCount = bytes
    }

    init?(frame: Rect) {
        guard let x = Int32(exactly: frame.minX), let y = Int32(exactly: frame.minY),
              let w = Int32(exactly: frame.size.width), let h = Int32(exactly: frame.size.height)
        else { return nil }
        self.init(width: Int(w), height: Int(h), originX: x, originY: y)
    }

    var frame: Rect {
        Rect(x: Double(originX), y: Double(originY), width: Double(width), height: Double(height))
    }
}

/// Pure geometry and RGBA transforms shared by the actual capture source and
/// synthetic privacy tests. No window enumeration, DPI query, image encoder,
/// input, disk, model or provider access lives here.
enum WindowsPixelPrivacy {
    enum Failure: Error, Equatable { case invalidGeometry, noCoverage, malformedBuffer }
    enum Coverage: Equatable { case display, verifiedWindow }

    private struct Edges {
        let minX: Double, minY: Double, maxX: Double, maxY: Double
    }

    /// Intersect in floating point BEFORE any integer conversion. UIA can
    /// return nonsensical or huge finite bounds. Disjoint finite bounds are
    /// legitimate on another monitor, but not proof for a scoped secure field.
    private static func clippedEdges(_ rect: Rect, footprint: WindowsPixelFootprint) throws -> Edges? {
        guard [rect.minX, rect.minY, rect.maxX, rect.maxY, rect.size.width, rect.size.height].allSatisfy(\.isFinite),
              rect.size.width > 0, rect.size.height > 0,
              rect.maxX > rect.minX, rect.maxY > rect.minY else { throw Failure.invalidGeometry }
        let frame = footprint.frame
        let minX = max(rect.minX, frame.minX), minY = max(rect.minY, frame.minY)
        let maxX = min(rect.maxX, frame.maxX), maxY = min(rect.maxY, frame.maxY)
        guard maxX > minX, maxY > minY else { return nil }
        return Edges(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// Keep exact clipped floating bounds for before/after verification. A
    /// clipped Rect reconstructs maxX/Y from origin + size; that reconstruction
    /// must never lose a sliver of secure coverage by rounding inward.
    static func verifiedClippedRect(_ rect: Rect, footprint: WindowsPixelFootprint) throws -> Rect {
        guard let clip = try clippedEdges(rect, footprint: footprint) else { throw Failure.noCoverage }
        let result = Rect(x: clip.minX, y: clip.minY, width: clip.maxX - clip.minX, height: clip.maxY - clip.minY)
        guard result.maxX == clip.maxX, result.maxY == clip.maxY else { throw Failure.invalidGeometry }
        return result
    }

    private struct PixelBounds {
        let xs: Range<Int>, ys: Range<Int>
    }

    private static func coverage(_ rect: Rect, footprint: WindowsPixelFootprint) throws -> PixelBounds? {
        guard let clip = try clippedEdges(rect, footprint: footprint) else { return nil }
        // Floor/ceil in SCREEN space before subtracting the integral origin:
        // subtracting large negative origins first could lose a fractional
        // sliver at the boundary. All clipped edges now fit in a small exact
        // integer range, irrespective of how large the original input was.
        let x0 = Int(Int64(clip.minX.rounded(.down)) - Int64(footprint.originX))
        let y0 = Int(Int64(clip.minY.rounded(.down)) - Int64(footprint.originY))
        let x1 = Int(Int64(clip.maxX.rounded(.up)) - Int64(footprint.originX))
        let y1 = Int(Int64(clip.maxY.rounded(.up)) - Int64(footprint.originY))
        guard x0 >= 0, y0 >= 0, x1 <= footprint.width, y1 <= footprint.height, x1 > x0, y1 > y0
        else { throw Failure.invalidGeometry }
        return PixelBounds(xs: x0..<x1, ys: y0..<y1)
    }

    /// Validate every mask before writing any. Even a malformed buffer or an
    /// unknown field geometry is purged before returning failure. The caller
    /// MUST still refuse/throw instead of encoding this failed picture.
    static func paint(_ rects: [Rect], in rgba: inout [UInt8], width: Int, height: Int,
                      originX: Int32, originY: Int32, policy: Coverage) throws {
        do {
            guard let footprint = WindowsPixelFootprint(width: width, height: height, originX: originX, originY: originY)
            else { throw Failure.invalidGeometry }
            guard rgba.count == footprint.byteCount else { throw Failure.malformedBuffer }
            var boxes: [PixelBounds] = []
            for rect in rects {
                if let bounds = try coverage(rect, footprint: footprint) {
                    boxes.append(bounds)
                } else if policy == .verifiedWindow {
                    throw Failure.noCoverage
                }
            }
            for box in boxes {
                for y in box.ys {
                    var i = (y * width + box.xs.lowerBound) * 4
                    for _ in box.xs {
                        rgba[i] = 0x18; rgba[i + 1] = 0x18; rgba[i + 2] = 0x1C; rgba[i + 3] = 0xFF
                        i += 4
                    }
                }
            }
        } catch {
            // An unverified buffer must not accidentally survive an older
            // caller that mishandles the error. No bytes from it remain.
            for index in rgba.indices {
                switch index % 4 {
                case 0, 1: rgba[index] = 0x18
                case 2: rgba[index] = 0x1C
                default: rgba[index] = 0xFF
                }
            }
            throw error
        }
    }

    /// Same nearest-neighbour sizing as the previous capture source; this
    /// consumes already masked pixels. Downscaling never samples the original
    /// unmasked buffer or independently rounds a transformed secure rectangle.
    static func downscaled(_ pixels: [UInt8], width: Int, height: Int,
                           maxDimension: Int) -> ([UInt8], Int, Int)? {
        guard let source = WindowsPixelFootprint(width: width, height: height, originX: 0, originY: 0),
              source.byteCount == pixels.count else { return nil }
        guard maxDimension > 0, max(width, height) > maxDimension else { return (pixels, width, height) }
        let scale = Double(maxDimension) / Double(max(width, height))
        let outWidth = max(1, Int(Double(width) * scale)), outHeight = max(1, Int(Double(height) * scale))
        guard let outputSize = WindowsPixelFootprint(width: outWidth, height: outHeight, originX: 0, originY: 0)
        else { return nil }
        // Reuse the exact original nearest-neighbour X mapping for every
        // row; keep the small lookup allocation amortized (not for strips).
        let offsets = outHeight >= 4 ? (0..<outWidth).map {
            min(width - 1, Int(Double($0) / scale)) * 4
        } : []
        let output = [UInt8](unsafeUninitializedCapacity: outputSize.byteCount) { destination, initialized in
            pixels.withUnsafeBufferPointer { source in
                let input = source.baseAddress!, output = destination.baseAddress!
                offsets.withUnsafeBufferPointer { columns in
                    for y in 0..<outHeight {
                        let sourceY = min(height - 1, Int(Double(y) / scale))
                        let sourceRow = input + sourceY * width * 4
                        let outputRow = output + y * outWidth * 4
                        for x in 0..<outWidth {
                            // No rounding or sampling change; fixed four-byte
                            // copies preserve channel values on every host.
                            let from = offsets.isEmpty ? min(width - 1, Int(Double(x) / scale)) * 4 : columns[x]
                            UnsafeMutableRawPointer(outputRow + x * 4)
                                .copyMemory(from: UnsafeRawPointer(sourceRow + from), byteCount: 4)
                        }
                    }
                }
            }
            // Checked sizes and loops above wrote each of the exact four bytes
            // of every output pixel. Nothing uninitialized can be published.
            initialized = outputSize.byteCount
        }
        return (output, outWidth, outHeight)
    }
}
