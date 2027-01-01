import Testing
@testable import LumiereWindows

@Suite("32-bit GDI row conversion on invented bytes only")
struct WindowsGDIRowConversionTests {
    @Test("An odd centre row is swizzled once, and no GDI alpha is trusted")
    func oddCentreAndOpaqueAlpha() {
        let input: [UInt8] = [1,2,3,0, 4,5,6,177,   7,8,9,18, 10,11,12,255,
                              13,14,15,93, 16,17,18,41]
        var pixels = input
        #expect(WindowsGDIRowConversion.makeTopDownOpaqueRGBA(&pixels, width: 2, height: 3))
        #expect(pixels == [15,14,13,255, 18,17,16,255, 9,8,7,255, 12,11,10,255,
                           3,2,1,255, 6,5,4,255])
        #expect(input.first == 1 && input.last == 41) // COW: aliased fixture input was not modified
    }

    @Test("Padded, truncated, zero and too-large inputs cannot become an image")
    func imperfectShapeIsRefused() {
        for (w,h,n) in [(0,1,0),(-1,1,4),(1,0,1),(1,1,3),(1,1,5),(3,2,28),
                        (8192,8193,1),(Int.max,2,0)] {
            let input = [UInt8](repeating: 0xD5, count: n)
            var pixels = input
            #expect(!WindowsGDIRowConversion.makeTopDownOpaqueRGBA(&pixels,width:w,height:h))
            #expect(pixels == input)
        }
    }
}
