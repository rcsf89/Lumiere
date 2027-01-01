import Foundation
import Testing
import LumiereCore
@testable import LumiereWindows

@Suite("Physical screenshot privacy geometry (synthetic only)")
struct WindowsPixelPrivacyTests {
    private static let opaque: [UInt8] = [0x18, 0x18, 0x1C, 0xFF]
    private static let plain: [UInt8] = [0xD4, 0xA7, 0x91, 0x73]

    private func image(_ width: Int, _ height: Int) -> [UInt8] {
        Array(repeating: Self.plain, count: width * height).flatMap { $0 }
    }
    private func pixel(_ rgba: [UInt8], _ x: Int, _ y: Int, width: Int) -> [UInt8] {
        let i = (y * width + x) * 4
        return Array(rgba[i..<i+4])
    }
    /// Independent pixel-cell overlap oracle, no calls to the helper's rounding.
    private func assertCoverage(_ masks: [Rect], width: Int, height: Int,
                                originX: Int32, originY: Int32) throws {
        var rgba = image(width, height)
        try WindowsPixelPrivacy.paint(masks, in: &rgba, width: width, height: height,
                                     originX: originX, originY: originY, policy: .verifiedWindow)
        for y in 0..<height {
            for x in 0..<width {
                let left = Double(Int64(originX) + Int64(x)), top = Double(Int64(originY) + Int64(y))
                let inside = masks.contains {
                    max(left, $0.minX) < min(left + 1, $0.maxX) &&
                    max(top, $0.minY) < min(top + 1, $0.maxY)
                }
                #expect(pixel(rgba, x, y, width: width) == (inside ? Self.opaque : Self.plain))
            }
        }
    }

    @Test func fractionalNegativeMonitorPartialAndOverlappingBoundsCoverEveryPixel() throws {
        try assertCoverage([
            .init(x: -1922.5, y: -1081.2, width: 4.01, height: 3.21),
            .init(x: -1915.9, y: -1077.6, width: 5.2, height: 4.75),
            .init(x: -1919.1, y: -1079.1, width: 3.2, height: 2.45),
        ], width: 8, height: 6, originX: -1920, originY: -1080)
        // Every integer-aligned border is half-open: touching, without
        // overlap, is neither a missing masked pixel nor an extra pixel.
        try assertCoverage([.init(x: -5, y: -4, width: 2, height: 2)],
                           width: 4, height: 4, originX: -6, originY: -5)
        try assertCoverage([.init(x: 0.9, y: 1.1, width: 0.2, height: 0.9)],
                           width: 4, height: 4, originX: 0, originY: 0)
    }

    @Test func hugeFiniteEdgesAreClippedWithoutIntegerOverflowAndMalformedGeometryPurged() throws {
        let huge = Double.greatestFiniteMagnitude
        // The entire negative-origin frame is inside a huge but finite mask.
        try assertCoverage([.init(x: -huge, y: -huge, width: huge, height: huge)],
                           width: 4, height: 4, originX: -10, originY: -8)
        try assertCoverage([.init(x: Double(Int32.max), y: Double(Int32.max), width: 4, height: 4)],
                           width: 4, height: 4, originX: Int32.max, originY: Int32.max)
        for bad in [Rect(x: .nan, y: 0, width: 1, height: 1),
                    Rect(x: huge, y: 0, width: huge, height: 1),
                    Rect(x: 1.0e30, y: 0, width: 1, height: 1),
                    Rect(x: 0, y: 0, width: 0, height: 1),
                    Rect(x: 0, y: 0, width: -1, height: 1)] {
            var rgba = image(4,4)
            let result = Result {
                try WindowsPixelPrivacy.paint([.init(x: 0, y: 0, width: 1, height: 1), bad],
                    in: &rgba, width: 4, height: 4, originX: 0, originY: 0, policy: .verifiedWindow)
            }
            guard case .failure(WindowsPixelPrivacy.Failure.invalidGeometry) = result else {
                Issue.record("Invalid bound did not reject"); continue
            }
            #expect(rgba == Array(repeating: Self.opaque, count: 16).flatMap { $0 })
        }
    }

    @Test func malformedStorageZeroExtentAndOverflowRejectAndPurge() {
        for (width, height, count) in [(4,4,63),(4,4,65),(0,4,64),(4,-1,64),(Int.max,2,64),
                                       (Int(Int32.max),Int(Int32.max),64)] {
            var rgba = [UInt8](repeating: 0xAB, count: count)
            do {
                try WindowsPixelPrivacy.paint([], in: &rgba, width: width, height: height,
                                              originX: 0, originY: 0, policy: .verifiedWindow)
                Issue.record("Invalid buffer accepted")
            } catch {
                #expect(!rgba.contains(0xAB) && rgba.count == count)
            }
            #expect(WindowsPixelPrivacy.downscaled(rgba, width: width, height: height, maxDimension: 1) == nil)
        }
    }

    @Test func offWindowSecureFieldFailsWhileOtherMonitorDisplayMaskIsDisjoint() throws {
        let disjoint = Rect(x: -50, y: -50, width: 20, height: 20)
        let touching = Rect(x: -1, y: -1, width: 1, height: 1)
        let frame = try #require(WindowsPixelFootprint(width: 4, height: 4, originX: 0, originY: 0))
        var rgba = image(4, 4)
        try WindowsPixelPrivacy.paint([disjoint, touching], in: &rgba, width: 4, height: 4,
                                     originX: 0, originY: 0, policy: .display)
        #expect(rgba == image(4, 4))
        for box in [disjoint, touching] {
            #expect(throws: WindowsPixelPrivacy.Failure.noCoverage) {
                try WindowsPixelPrivacy.verifiedClippedRect(box, footprint: frame)
            }
            rgba = image(4,4)
            do {
                try WindowsPixelPrivacy.paint([box], in: &rgba, width: 4,height: 4,
                                             originX: 0,originY: 0,policy: .verifiedWindow)
                Issue.record("Off-window secure box accepted")
            } catch {
                #expect(rgba == Array(repeating: Self.opaque, count: 16).flatMap { $0 })
            }
        }
    }

    @Test func emptyVerifiedMaskSetKeepsValidPixelsOnlyAfterCallerCoverage() throws {
        var rgba = image(4, 4)
        try WindowsPixelPrivacy.paint([], in: &rgba, width: 4, height: 4,
                                     originX: 0, originY: 0, policy: .verifiedWindow)
        #expect(rgba == image(4, 4))
    }

    @Test func fractionalClippingNeverLosesFarEdgeAndExactFootprintsRejectResize() throws {
        let original = try #require(WindowsPixelFootprint(frame: .init(x: -4, y: -5, width: 8, height: 9)))
        let full = try WindowsPixelPrivacy.verifiedClippedRect(.init(x: -4.25, y: -5.25, width: 9, height: 10), footprint: original)
        #expect(full == original.frame)
        let requested = Rect(x: -1.75, y: -2.35, width: 3.5, height: 3.25)
        let same = try WindowsPixelPrivacy.verifiedClippedRect(requested, footprint: original)
        #expect(same == requested)
        let moved = try #require(WindowsPixelFootprint(frame: .init(x: -3, y: -5, width: 8, height: 9)))
        let resized = try #require(WindowsPixelFootprint(frame: .init(x: -4, y: -5, width: 9, height: 9)))
        #expect(original != moved && original != resized)
        for frame in [Rect(x: -4.2, y: -5,width: 8,height: 9), Rect(x: -4, y: -5,width: 8.2,height: 9),
                      Rect(x: .infinity, y: 0,width: 8,height: 9), Rect(x: 0,y: 0,width: 0,height: 9)] {
            #expect(WindowsPixelFootprint(frame: frame) == nil)
        }
    }

    @Test func nonUnitDPIAndUnevenDownscaleDoNotSampleRawSecurePixels() throws {
        // Simulate physical geometry which would correspond to 150% and 200%
        // displays. UIA bounds are already PHYSICAL; never multiply them by
        // DPI again. The test samples only artificial colours, not real UI.
        for dpi in [1.5, 2.0] {
            let width = Int(6 * dpi)
            let height = Int(5 * dpi)
            let ox: Int32 = -1920, oy: Int32 = -240
            let secure = Rect(x: Double(ox) + 1.25*dpi, y: Double(oy) + 0.75*dpi,
                              width: 2.25*dpi, height: 2.50*dpi)
            var rgba = image(width, height)
            // A secret canary occupies every raw pixel with any overlap.
            for y in 0..<height {
                for x in 0..<width {
                    let gx = Double(Int(ox) + x), gy = Double(Int(oy) + y)
                    if gx < secure.maxX && gx + 1 > secure.minX && gy < secure.maxY && gy + 1 > secure.minY {
                        let i = (y * width + x)*4
                        rgba[i..<i+4] = [0xAB,0xAB,0xAB,0xAB]
                    }
                }
            }
            #expect(rgba.contains(0xAB))
            try WindowsPixelPrivacy.paint([secure], in: &rgba, width: width, height: height,
                    originX: ox, originY: oy, policy: .verifiedWindow)
            #expect(!rgba.contains(0xAB))
            for limit in [1,3,4,5,100] {
                let result = try #require(WindowsPixelPrivacy.downscaled(rgba, width: width, height: height, maxDimension: limit))
                let scale = min(1, Double(limit) / Double(max(width,height)))
                #expect(result.1 == max(1, Int(Double(width)*scale)))
                #expect(result.2 == max(1, Int(Double(height)*scale)))
                for y in 0..<result.2 {
                    for x in 0..<result.1 {
                        let xx = min(width-1, Int(Double(x)/scale)), yy = min(height-1, Int(Double(y)/scale))
                        #expect(pixel(result.0, x, y, width: result.1) == pixel(rgba, xx, yy, width: width))
                    }
                }
                #expect(!result.0.contains(0xAB))
            }
        }
    }
    @Test func nativeCoverageDefaultsAbsentAndNeverSerializes() throws {
        let field = ScreenElement(id: ElementID(rawValue: "fixture"), role: .textField,
            rawRole: "Edit", frame: .init(x: 0, y: 0, width: 4, height: 4))
        var snapshot = AccessibilitySnapshot(app: AppRef(name: "Fixture", pid: 7), elements: [field], capturedAt: Date())
        #expect(snapshot.nativePrivacyMaskBounds == nil)
        snapshot.nativePrivacyMaskBounds = [field.id: .init(x: 0, y: 0, width: 5, height: 5)]
        let encoded = try JSONEncoder().encode(snapshot)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("nativePrivacyMaskBounds"))
        let decoded = try JSONDecoder().decode(AccessibilitySnapshot.self, from: encoded)
        #expect(decoded.nativePrivacyMaskBounds == nil)
        #expect(decoded.elements == [field])
    }

    @Test func optimizedReductionPreservesEveryOriginalSampleAndChannel() throws {
        for (w,h) in [(1,1),(3,7),(7,3),(17,19),(31,28),(1,97),(97,1),(33,33)] {
            let rgba = (0..<w*h*4).map { UInt8(truncatingIfNeeded: $0*73 ^ ($0>>3)) }
            for limit in [-1,0,1,2,3,4,5,7,13,64,100] {
                let found = try #require(WindowsPixelPrivacy.downscaled(rgba, width: w, height: h, maxDimension: limit))
                if limit <= 0 || max(w,h) <= limit {
                    #expect(found.0 == rgba && found.1 == w && found.2 == h)
                    continue
                }
                let scale=Double(limit)/Double(max(w,h))
                let ew=max(1,Int(Double(w)*scale)), eh=max(1,Int(Double(h)*scale))
                #expect(found.1==ew && found.2==eh && found.0.count==ew*eh*4)
                for y in 0..<eh {
                    for x in 0..<ew {
                        let sx=min(w-1,Int(Double(x)/scale)), sy=min(h-1,Int(Double(y)/scale))
                        #expect(pixel(found.0,x,y,width:ew)==pixel(rgba,sx,sy,width:w))
                    }
                }
            }
        }
    }

}

@Suite("Native capture sequencing without a native capture")
struct WindowsCaptureLifetimeTests {
    enum Fault: Error { case revoked, select, render, restore, read }

    @Test func nativeCaptureBudgetRejectsHugeButRepresentableBuffers() {
        for (width, height, expected) in [(1, 1, true), (7680, 4320, true), (8192, 8192, true),
            (8193, 8192, false), (Int(Int32.max), 1, false), (1, Int(Int32.max), false)] {
            #expect(WindowsPixelFootprint(width: width, height: height, originX: -10, originY: -10)?.fitsNativeCaptureBudget == expected)
        }
    }

    @Test func selectionAndRestorationBracketReadAndCheckEveryBoundary() throws {
        var events: [String] = []
        let output = try WindowsCaptureLifetime.renderAndRead(select: {
            events.append("select"); return 71
        }, restore: { original in
            #expect(original == 71); events.append("restore")
        }, verify: { events.append("verify") }, render: { events.append("render") }, read: {
            events.append("read"); return 17
        })
        #expect(output == 17)
        #expect(events == ["select", "verify", "render", "verify", "restore", "verify", "read", "verify"])
    }

    @Test func invalidatedPermitNeverStartsRenderOrReleasesPixels() {
        for expireAt in 1...4 {
            var verifies = 0, renders = 0, reads = 0, restores = 0
            #expect(throws: Fault.revoked) {
                try WindowsCaptureLifetime.renderAndRead(select: { 71 }, restore: { token in
                    #expect(token == 71); restores += 1
                }, verify: {
                    verifies += 1
                    if verifies == expireAt { throw Fault.revoked }
                }, render: { renders += 1 }, read: { reads += 1; return 17 })
            }
            #expect(restores == 1)
            #expect(renders == (expireAt == 1 ? 0 : 1))
            #expect(reads == (expireAt == 4 ? 1 : 0))
        }
    }

    @Test func failedSelectionRenderRestoreOrReadIsAlwaysTerminal() {
        for fault in [Fault.select, .render, .restore, .read] {
            var rendered = 0, restored = 0, read = 0
            #expect(throws: fault) {
                try WindowsCaptureLifetime.renderAndRead(select: {
                    if fault == .select { throw fault }; return 71
                }, restore: { token in
                    #expect(token == 71); restored += 1
                    if fault == .restore { throw fault }
                }, verify: {}, render: {
                    rendered += 1
                    if fault == .render { throw fault }
                }, read: {
                    read += 1
                    if fault == .read { throw fault }; return 17
                })
            }
            #expect(rendered == (fault == .select ? 0 : 1))
            #expect(restored == (fault == .select ? 0 : fault == .restore ? 2 : 1))
            #expect(read == (fault == .read ? 1 : 0))
        }
    }
}


@Suite("Native physical coordinate admission without Win32")
struct WindowsCaptureGeometryTests {
    @Test func dpiPolicyRequiresExplicitPerMonitorThreadContext() {
        // Synthetic flags represent OS-level equivalence, not numerical
        // equality of native DPI handles. No WinSDK call occurs here.
        for (context, allowed) in [(nil as Int?, false), (0, false), (1, false), (2, true), (3, true),
            (4, false), (0x102, true), (0x103, true), (0x401, false), (0xffff, false)] {
            var comparisons = 0
            let result = WindowsCaptureDpiPolicy.permits(context, isPerMonitor: {
                comparisons += 1; return $0 == 2 || $0 == 0x102
            }, isPerMonitorV2: {
                comparisons += 1; return $0 == 3 || $0 == 0x103
            })
            #expect(result == allowed)
            if context == nil { #expect(comparisons == 0) }
        }
        var actual: Int? = 3
        func permits() -> Bool { WindowsCaptureDpiPolicy.permits(actual, isPerMonitor: { $0 == 2 }, isPerMonitorV2: { $0 == 3 }) }
        #expect(permits())
        actual = 1 // change between initial scope and native render boundary
        #expect(!permits())
        actual = nil
        #expect(!permits())
    }

    @Test func signedNativeEdgesAreWidenedBeforeSubtraction() {
        #expect(WindowsNativeGeometry.monitorExtent(from: -1920, to: 0) == 1920)
        #expect(WindowsNativeGeometry.monitorExtent(from: Int32.min, to: -1) == Int32.max)
        #expect(WindowsNativeGeometry.monitorExtent(from: Int32.min, to: 0) == nil)
        #expect(WindowsNativeGeometry.monitorExtent(from: Int32.min, to: Int32.max) == nil)
        #expect(WindowsNativeGeometry.monitorExtent(from: Int32.max, to: Int32.min) == nil)
        #expect(WindowsNativeGeometry.monitorExtent(from: 10, to: 10) == nil)
        let extremes = WindowsNativeGeometry.windowRect(left: Int32.min, top: Int32.min,
            right: Int32.max, bottom: Int32.max)
        #expect(extremes?.size.width == 4_294_967_295 && extremes?.size.height == 4_294_967_295)
        #expect(extremes?.maxX == Double(Int32.max) && extremes?.maxY == Double(Int32.max))
        #expect(extremes.flatMap { WindowsPixelFootprint(frame: $0) } == nil)
        #expect(WindowsNativeGeometry.windowRect(left: 5, top: 0, right: -5, bottom: 10) == nil)
        #expect(WindowsNativeGeometry.windowRect(left: -1920, top: -40, right: 0, bottom: 1040)
                == Rect(x: -1920, y: -40, width: 1920, height: 1080))
    }
}
