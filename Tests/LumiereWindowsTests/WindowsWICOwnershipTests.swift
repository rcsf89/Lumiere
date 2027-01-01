import Foundation
import Testing
import CWinNative
import LumierePlatform

/// Opt for these generated pixels when qualifying WIC. No HWND, GDI screen,
/// microphone, provider, app window or external image is opened.
@Suite("Windows WIC ownership with generated pixels only")
struct WindowsWICOwnershipTests {
    @Test(arguments: [Int32(0), 1])
    func transfersTheSameEncodedBytesThatTheCopyingBridgeReturned(format: Int32) throws {
        let w = 17, h = 9
        let rgba = (0..<(w*h*4)).map { UInt8(truncatingIfNeeded: ($0 * 53) ^ ($0 / 7)) }
        var slot: UnsafeMutablePointer<UInt8>?
        var count = 0
        let status = rgba.withUnsafeBufferPointer {
            lumiere_win_encode_image($0.baseAddress, Int32(w), Int32(h), format, 0.8, &slot, &count)
        }
        // Only a test makes an oracle copy, from this exact successful native
        // output. Re-encoding independently might legitimately change metadata.
        let oracle: Data? = if status == 0, let slot, (1...NativeEncodedImageBytes.maximumCount).contains(count) {
            Data(bytes: slot, count: count)
        } else { nil }
        let adopted = NativeEncodedImageBytes.take(status: status, buffer: &slot, count: count,
                                                  release: { lumiere_win_free($0) })
        #expect(slot == nil)
        let bytes = try #require(adopted)
        #expect(bytes == oracle)
        if format == 0 {
            #expect(bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
            #expect(bytes.suffix(12) == Data([0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]))
        } else {
            #expect(bytes.starts(with: [0xFF, 0xD8]))
            #expect(bytes.suffix(2) == Data([0xFF, 0xD9]))
        }
    }

    @Test("Invalid input resets both out parameters without allocating or calling WIC")
    func invalidInputHasEmptyOutputs() {
        let sentinel = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { sentinel.deallocate() }
        var slot: UnsafeMutablePointer<UInt8>? = sentinel
        var count = 91
        let status = lumiere_win_encode_image(nil, 1, 1, 0, 0, &slot, &count)
        #expect(status != 0)
        #expect(slot == nil)
        #expect(count == 0)
    }
}
