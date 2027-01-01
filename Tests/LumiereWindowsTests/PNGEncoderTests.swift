import Foundation
import Testing
@testable import LumiereWindows

@Suite("Dependency-free PNG fallback (synthetic only)")
struct PNGEncoderTests {
    private func read32(_ bytes: [UInt8], _ i: Int) -> UInt32 {
        (UInt32(bytes[i]) << 24) | (UInt32(bytes[i + 1]) << 16) |
        (UInt32(bytes[i + 2]) << 8) | UInt32(bytes[i + 3])
    }
    // Independent bitwise CRC, intentionally not a production table.
    private func crc(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes {
            c ^= UInt32(b)
            for _ in 0..<8 { c = (c >> 1) ^ ((c & 1) == 1 ? 0xEDB8_8320 : 0) }
        }
        return c ^ 0xFFFF_FFFF
    }

    private func decodeStored(_ data: Data, width: Int, height: Int) throws -> [UInt8] {
        let bytes = [UInt8](data)
        #expect(Array(bytes.prefix(8)) == [0x89,0x50,0x4E,0x47,0x0D,0x0A,0x1A,0x0A])
        var offset = 8, types: [String] = [], compressed: [UInt8] = []
        while offset < bytes.count {
            let count = Int(read32(bytes, offset)); offset += 4
            let type = String(decoding: bytes[offset..<offset+4], as: UTF8.self)
            types.append(type)
            #expect(crc(bytes[offset..<offset+4+count]) == read32(bytes,offset+4+count))
            let payload = Array(bytes[offset+4..<offset+4+count])
            if type == "IHDR" {
                #expect(read32(payload,0) == UInt32(width) && read32(payload,4) == UInt32(height))
                #expect(Array(payload[8...]) == [8,6,0,0,0])
            } else if type == "IDAT" { compressed = payload }
            offset += count + 8
        }
        #expect(types == ["IHDR","IDAT","IEND"] && offset == bytes.count)
        #expect(Array(compressed.prefix(2)) == [0x78,0x01])
        offset = 2
        var filtered: [UInt8] = []
        var final = false
        while !final {
            let marker = compressed[offset]
            #expect(marker == 0 || marker == 1)
            final = marker == 1
            let length = Int(compressed[offset+1]) + 256*Int(compressed[offset+2])
            let inverse = UInt16(compressed[offset+3]) + 256*UInt16(compressed[offset+4])
            #expect(inverse == ~UInt16(length))
            #expect(length > 0 && (final || length == 65_535))
            offset += 5
            filtered.append(contentsOf: compressed[offset..<offset+length])
            offset += length
        }
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in filtered { a=(a+UInt32(byte))%65_521; b=(b+a)%65_521 }
        #expect(read32(compressed,offset) == (b << 16 | a) && offset + 4 == compressed.count)
        #expect(filtered.count == height*(1+4*width))
        var result: [UInt8] = []
        for y in 0..<height {
            let row = y*(1+4*width)
            #expect(filtered[row] == 0)
            result += filtered[(row+1)..<(row+1+4*width)]
        }
        return result
    }

    @Test(arguments: [[1,1],[7,5],[54,302],[64,255],[64,510],[16_384,1],[247,85],[1,13_108]])
    func byteLayoutAndEveryRgbaPixelAreIntact(_ size: [Int]) throws {
        let (w,h) = (size[0],size[1])
        var rgba = (0..<w*h*4).map { UInt8(truncatingIfNeeded: ($0*73) ^ ($0>>3) ^ 27) }
        for y in 0..<min(3,h) {
            for x in 0..<min(2,w) {
                let i = (y*w+x)*4
                rgba[i..<i+4] = [0x18,0x18,0x1C,0xFF]
            }
        }
        let bytes = try #require(PNGEncoder.encodeRGBA(width: w,height: h,rgba: rgba))
        let decoded = try decodeStored(bytes,width: w,height: h)
        #expect(decoded == rgba)
    }

    @Test func malformedDimensionsCountAndArithmeticRefuseWithoutAllocation() {
        for (w,h) in [(0,1),(1,0),(-1,1),(1,-1),(Int.max,Int.max),
                      (Int(Int32.max),Int(Int32.max)),(Int(Int32.max)+1,1),(65_536,65_536)] {
            #expect(PNGEncoder.encodeRGBA(width: w,height: h,rgba: []) == nil)
        }
        #expect(PNGEncoder.encodeRGBA(width: 2,height: 2,rgba: [0,1,2,3]) == nil)
        #expect(PNGEncoder.encodeRGBA(width: 1,height: 1,rgba: [0,1,2,3,4]) == nil)
    }
}
