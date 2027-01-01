import Foundation

/// Dependency-free PNG fallback: filter 0, stored DEFLATE, one IDAT chunk.
/// Preserve the original encoder's byte format without allocating filtered
/// rows, a copied byte array, a second zlib buffer or a duplicate CRC input.
enum PNGEncoder {
    // Limit only the dependency-free fallback allocation (not WIC settings).
    // Includes signature, headers, filter bytes, checksums and block overhead.
    private static let maximumOutputBytes = 256 * 1024 * 1024

    private struct Layout {
        let rowBytes: Int
        let filtered: Int
        let blocks: Int
        let zlib: Int
        let total: Int

        init?(width: Int, height: Int, rgbaCount: Int) {
            guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max)
            else { return nil }
            let (row, rowOverflow) = width.multipliedReportingOverflow(by: 4)
            let (raw, rawOverflow) = row.multipliedReportingOverflow(by: height)
            guard !rowOverflow, !rawOverflow, raw == rgbaCount, raw > 0, raw < maximumOutputBytes
            else { return nil }
            let (stride, strideOverflow) = row.addingReportingOverflow(1)
            let (filtered, filterOverflow) = stride.multipliedReportingOverflow(by: height)
            guard !strideOverflow, !filterOverflow, filtered > 0, filtered < maximumOutputBytes
            else { return nil }
            let blocks = filtered / 65_535 + (filtered % 65_535 == 0 ? 0 : 1)
            // All addends are bounded above by maximumOutputBytes. With
            // this count limit, sizing and subsequent UInt32 conversions fit.
            let zlib = filtered + blocks * 5 + 6
            let total = zlib + 57
            guard zlib <= Int(Int32.max), total <= maximumOutputBytes else { return nil }
            rowBytes = row
            self.filtered = filtered; self.blocks = blocks; self.zlib = zlib; self.total = total
        }
    }

    static func encodeRGBA(width: Int, height: Int, rgba: [UInt8]) -> Data? {
        guard let layout = Layout(width: width, height: height, rgbaCount: rgba.count) else { return nil }
        var result = Data(count: layout.total)
        result.withUnsafeMutableBytes { destination in
            rgba.withUnsafeBufferPointer { source in
                // Positive validated dimensions imply both allocations are nonempty.
                var out = Writer(bytes: destination.bindMemory(to: UInt8.self).baseAddress!)
                let input = source.baseAddress!
                out.be32(0x8950_4E47); out.be32(0x0D0A_1A0A)
                let ihdr = out.beginChunk(length: 13, type: 0x4948_4452) // IHDR
                out.be32(UInt32(width)); out.be32(UInt32(height))
                out.byte(8); out.byte(6); out.byte(0); out.byte(0); out.byte(0)
                out.endChunk(from: ihdr)

                let idat = out.beginChunk(length: layout.zlib, type: 0x4944_4154) // IDAT
                out.byte(0x78); out.byte(0x01)
                var remaining = layout.filtered
                var sourceOffset = 0, rowRemaining = 0
                var adler = Adler()
                for _ in 0..<layout.blocks {
                    let count = min(remaining, 65_535)
                    out.byte(remaining == count ? 1 : 0)
                    out.le16(UInt16(count)); out.le16(~UInt16(count))
                    let blockStart = out.offset
                    var available = count
                    while available > 0 {
                        if rowRemaining == 0 {
                            // PNG filter byte, then one row. A DEFLATE block
                            // can end before, inside or immediately after a row.
                            out.byte(0)
                            rowRemaining = layout.rowBytes
                            available -= 1
                        }
                        let take = min(available, rowRemaining)
                        if take > 0 {
                            out.copy(from: input + sourceOffset, count: take)
                            sourceOffset += take; rowRemaining -= take
                            available -= take
                        }
                    }
                    adler.update(UnsafePointer(out.bytes + blockStart), count: count)
                    remaining -= count
                }
                out.be32(adler.value)
                out.endChunk(from: idat)
                let iend = out.beginChunk(length: 0, type: 0x4945_4E44) // IEND
                out.endChunk(from: iend)
                // Sizing depends exclusively on the same validated counts and
                // exact headers above. No caller-supplied pointer or capacity.
                assert(out.offset == layout.total && sourceOffset == source.count && remaining == 0)
            }
        }
        return result
    }

    private struct Writer {
        let bytes: UnsafeMutablePointer<UInt8>
        var offset = 0
        mutating func byte(_ value: UInt8) { bytes[offset] = value; offset += 1 }
        mutating func be32(_ value: UInt32) {
            byte(UInt8(truncatingIfNeeded: value >> 24)); byte(UInt8(truncatingIfNeeded: value >> 16))
            byte(UInt8(truncatingIfNeeded: value >> 8)); byte(UInt8(truncatingIfNeeded: value))
        }
        mutating func le16(_ value: UInt16) {
            byte(UInt8(truncatingIfNeeded: value)); byte(UInt8(truncatingIfNeeded: value >> 8))
        }
        mutating func copy(from source: UnsafePointer<UInt8>, count: Int) {
            UnsafeMutableRawPointer(bytes + offset).copyMemory(from: UnsafeRawPointer(source), byteCount: count)
            offset += count
        }
        mutating func beginChunk(length: Int, type: UInt32) -> Int {
            be32(UInt32(length))
            let start = offset
            be32(type)
            return start
        }
        mutating func endChunk(from start: Int) {
            // CRC over the type and payload already stored contiguously in
            // the destination, never a separately materialized Data.
            let crc = PNGEncoder.crc32(UnsafePointer(bytes + start), count: offset - start)
            be32(crc)
        }
    }

    /// The standard Adler NMAX (5552) keeps both UInt32 sums bounded even
    /// for all-255 input and initially maximal reduced sums. Modulo once
    /// per group, not two divisions per byte.
    private struct Adler {
        var a: UInt32 = 1, b: UInt32 = 0
        mutating func update(_ bytes: UnsafePointer<UInt8>, count: Int) {
            var offset = 0
            while offset < count {
                let end = offset + min(5_552, count - offset)
                while offset < end {
                    a &+= UInt32(bytes[offset])
                    b &+= a
                    offset += 1
                }
                a %= 65_521; b %= 65_521
            }
        }
        var value: UInt32 { (b << 16) | a }
    }

    /// Reflected IEEE CRC-32: four slices of the same original 256-entry
    /// polynomial table. Explicit little-endian bytes avoid unaligned
    /// loads and make this independent of host integer endianness.
    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 4 * 256)
        for index in 0..<256 {
            var crc = UInt32(index)
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (0xEDB8_8320 ^ (crc >> 1)) : crc >> 1 }
            table[index] = crc
        }
        for slice in 1..<4 {
            for index in 0..<256 {
                let previous = table[(slice - 1) * 256 + index]
                table[slice * 256 + index] = table[Int(previous & 0xFF)] ^ (previous >> 8)
            }
        }
        return table
    }()

    private static func crc32(_ bytes: UnsafePointer<UInt8>, count: Int) -> UInt32 {
        crcTable.withUnsafeBufferPointer { tables in
            let table = tables.baseAddress!
            var crc: UInt32 = 0xFFFF_FFFF
            var i = 0
            while count - i >= 4 {
                crc ^= UInt32(bytes[i]) | (UInt32(bytes[i + 1]) << 8) |
                    (UInt32(bytes[i + 2]) << 16) | (UInt32(bytes[i + 3]) << 24)
                crc = table[768 + Int(crc & 0xFF)] ^ table[512 + Int((crc >> 8) & 0xFF)] ^
                    table[256 + Int((crc >> 16) & 0xFF)] ^ table[Int(crc >> 24)]
                i += 4
            }
            while i < count {
                crc = table[Int((crc ^ UInt32(bytes[i])) & 0xFF)] ^ (crc >> 8)
                i += 1
            }
            return crc ^ 0xFFFF_FFFF
        }
    }
}
