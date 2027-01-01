import Foundation

/// Consumes the single owned allocation returned by the native image encoder.
package enum NativeEncodedImageBytes {
    // The native WIC producer enforces the same output limit before allocating.
    // The exact logical stream length (not HGLOBAL capacity) is passed here.
    package static let maximumCount = 512 * 1_024 * 1_024

    /// A non-nil pointer must be uniquely owned and have a matching releaser.
    /// On success the producer must have initialized at least `count` bytes.
    /// Nil out the caller's slot even on errors. Never borrow HGLOBAL storage.
    package static func take(status: Int32, buffer: inout UnsafeMutablePointer<UInt8>?,
                             count: Int, release: @escaping @Sendable (UnsafeMutableRawPointer) -> Void) -> Data? {
        guard let owned = buffer else { return nil }
        buffer = nil
        guard status == 0, count > 0, count <= maximumCount else {
            release(UnsafeMutableRawPointer(owned))
            return nil
        }
        // Foundation may inline a small value and release immediately. Use the
        // callback argument, not a captured pointer; do not assume callback timing.
        return Data(bytesNoCopy: owned, count: count, deallocator: .custom { pointer, _ in
            release(pointer)
        })
    }
}
