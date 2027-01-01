/// In-place conversion of the exact 32-bpp BI_RGB GetDIBits contract used by
/// WindowsScreenSource: bottom-up BGRA with unspecified alpha -> top-down opaque
/// RGBA. No HWNDs, pixel capture, allocation of another image, or publication.
enum WindowsGDIRowConversion {
    /// Returns false without touching bytes if the dimensions/storage disagree.
    /// The caller must discard the unverified raw buffer, not return it as RGBA.
    static func makeTopDownOpaqueRGBA(_ bytes: inout [UInt8], width: Int, height: Int) -> Bool {
        guard let shape = WindowsPixelFootprint(width: width, height: height, originX: 0, originY: 0),
              shape.fitsNativeCaptureBudget, bytes.count == shape.byteCount else { return false }
        let rowBytes = width * 4
        // At 32 bpp each row is already DWORD aligned, including odd widths;
        // never guess at arbitrary stride or consume a padded/truncated array.
        bytes.withUnsafeMutableBufferPointer { buffer in
            let p = buffer.baseAddress! // positive dimensions and exact count above
            for y in 0..<(height / 2) {
                var t = y * rowBytes
                var b = (height - 1 - y) * rowBytes
                for _ in 0..<width {
                    let topB = p[t], topG = p[t + 1], topR = p[t + 2]
                    p[t] = p[b + 2]; p[t + 1] = p[b + 1]; p[t + 2] = p[b]; p[t + 3] = 0xFF
                    p[b] = topR; p[b + 1] = topG; p[b + 2] = topB; p[b + 3] = 0xFF
                    t += 4; b += 4
                }
            }
            if !height.isMultiple(of: 2) {
                var m = (height / 2) * rowBytes
                for _ in 0..<width {
                    let blue = p[m]
                    p[m] = p[m + 2]; p[m + 2] = blue; p[m + 3] = 0xFF
                    m += 4
                }
            }
        }
        return true
    }
}
