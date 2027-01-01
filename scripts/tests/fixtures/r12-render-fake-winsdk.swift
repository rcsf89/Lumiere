// Deliberately tiny Linux stand-ins for the exact full WindowsScreenSource.
// This module opens no desktop, window, device or codec. Values are synthetic.
import Foundation
import Dispatch
import Glibc

public typealias HWND = Int
public typealias HDC = Int
public typealias HBITMAP = Int
public typealias HGDIOBJ = Int
public typealias HCURSOR = Int
public typealias DWORD = UInt32
public typealias UINT = UInt32
public typealias LONG_PTR = Int64
public let DWMWA_CLOAKED = FakeAttribute.cloaked
public enum FakeAttribute: Int32, Sendable { case cloaked = 14 }
public let GWL_EXSTYLE: Int32 = -20
public let WS_EX_LAYERED: UInt32 = 0x80000
public let SRCCOPY: UInt32 = 0x00CC0020
public let BI_RGB: UInt32 = 0
public let DIB_RGB_COLORS: UInt32 = 0
public let CURSOR_SHOWING: UInt32 = 1
public let DI_NORMAL: UInt32 = 3
public let DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE: Int = 2
public let DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2: Int = 3

public struct POINT { public var x: Int32 = 0; public var y: Int32 = 0; public init() {} }
public struct CURSORINFO {
    public var cbSize: DWORD = 0
    public var flags: DWORD = 0
    public var hCursor: HCURSOR? = nil
    public var ptScreenPos = POINT()
    public init() {}
}
public struct ICONINFO {
    public var xHotspot: DWORD = 0; public var yHotspot: DWORD = 0
    public var hbmMask: HBITMAP? = nil; public var hbmColor: HBITMAP? = nil
    public init() {}
}
public struct BITMAPINFOHEADER {
    public var biSize: DWORD = 0
    public var biWidth: Int32 = 0
    public var biHeight: Int32 = 0
    public var biPlanes: UInt16 = 0
    public var biBitCount: UInt16 = 0
    public var biCompression: DWORD = 0
    public init() {}
}
public struct BITMAPINFO { public var bmiHeader = BITMAPINFOHEADER(); public init() {} }

public enum FixtureBlock: String, Sendable { case none, metadata, printWindow, bits, encode }
public struct FixtureWindow: Sendable, Equatable {
    public var token: Int = 71
    public var pid: Int32 = 42
    public var x: Int32 = -4
    public var y: Int32 = 20
    public var width: Int32 = 8
    public var height: Int32 = 6
    public var visible = true
    public var iconic = false
    public var own = false
    public var passwordManager = false
    public init() {}
}

public final class FixtureOS: @unchecked Sendable {
    public static let world = FixtureOSHub()
    public let block: FixtureBlock
    public let entered = DispatchSemaphore(value: 0)
    public let unblock = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var windowValue = FixtureWindow()
    private var desktopValue = true
    private var foreignWindows = false
    private var parked = false
    private var eventsValue: [String] = []
    private var nativeThreads: Set<UInt64> = []
    private var acquiredDC = false
    private var createdDC = false
    private var createdBitmap = false
    private var selected = false
    private var encodedBytes: [UInt8] = []
    private var allocationCount = 0
    private var releaseCount = 0
    private var workerTaskLocalPresent = false
    private var forceCodecFailure = false
    private var printFails = false
    private var failRestore = false
    public init(block: FixtureBlock = .none, codecFailure: Bool = false,
                printFails: Bool = false, failRestore: Bool = false) {
        self.block = block; self.forceCodecFailure = codecFailure
        self.printFails = printFails; self.failRestore = failRestore
    }
    public var window: FixtureWindow { lock.withLock { windowValue } }
    public func setWindow(_ value: FixtureWindow) { lock.withLock { windowValue = value } }
    public var desktop: Bool { lock.withLock { desktopValue } }
    public func setDesktop(_ value: Bool) { lock.withLock { desktopValue = value } }
    public var ambiguousWindow: Bool { lock.withLock { foreignWindows } }
    public func setAmbiguousWindow() { lock.withLock { foreignWindows = true } }
    public var events: [String] { lock.withLock { eventsValue } }
    public var threads: Set<UInt64> { lock.withLock { nativeThreads } }
    public var encoderInput: [UInt8] { lock.withLock { encodedBytes } }
    public var allocations: Int { lock.withLock { allocationCount } }
    public var releases: Int { lock.withLock { releaseCount } }
    public var resourcesAreReleased: Bool { lock.withLock { !acquiredDC && !createdDC && !createdBitmap && !selected } }
    public var workerInheritedTaskLocal: Bool { lock.withLock { workerTaskLocalPresent } }
    public func noteWorkerTaskLocal(_ present: Bool) { lock.withLock { workerTaskLocalPresent = present } }
    private func mark(_ name: String, native: Bool = true) {
        lock.withLock {
            eventsValue.append(name)
            if native {
                precondition(fixtureIsWorker(), "a native render stage escaped the worker: \(name)")
                nativeThreads.insert(UInt64(pthread_self()))
            }
        }
    }
    public func metadata() {
        guard fixtureIsWorker() else { return }
        mark("metadata", native: true)
        _ = park(.metadata)
    }
    @discardableResult private func park(_ phase: FixtureBlock) -> Bool {
        let hold = lock.withLock {
            guard phase == self.block, !parked else { return false }
            parked = true
            return true
        }
        guard hold else { return true }
        entered.signal()
        guard unblock.wait(timeout: .now()+10) == .success else { mark("watchdog", native: false); return false }
        return true
    }
    public func getDC() -> HDC? {
        mark("getDC")
        lock.withLock { precondition(!acquiredDC); acquiredDC = true }
        return 101
    }
    public func createDC(_ source: HDC) -> HDC? {
        mark("createDC")
        lock.withLock { precondition(acquiredDC && !createdDC && source == 101); createdDC = true }
        return 102
    }
    public func createBitmap(_ source: HDC, width: Int32, height: Int32) -> HBITMAP? {
        mark("createBitmap")
        lock.withLock {
            precondition(acquiredDC && createdDC && !createdBitmap && source == 101)
            precondition(width == windowValue.width && height == windowValue.height)
            createdBitmap = true
        }
        return 103
    }
    public func select(_ dc: HDC, _ bitmap: HGDIOBJ) -> HGDIOBJ? {
        mark(bitmap == 103 ? "select" : "restore")
        return lock.withLock {
            precondition(createdDC && createdBitmap && dc == 102)
            if bitmap == 103 { precondition(!selected); selected = true; return 104 }
            precondition(bitmap == 104 && selected)
            if failRestore { return nil }
            selected = false; return 103
        }
    }
    public func render(_ token: HWND, _ dc: HDC, _ flags: UINT) -> Bool {
        mark("print-enter")
        lock.withLock {
            precondition(selected && dc == 102 && flags == 2)
            precondition(token == windowValue.token, "render not bound to admitted target")
        }
        let released = park(.printWindow)
        mark("print-return")
        return released && !lock.withLock { printFails }
    }
    public func bits(_ dc: HDC, _ bitmap: HBITMAP, _ start: UINT, _ lines: UINT,
                     _ output: UnsafeMutableRawPointer?, _ header: BITMAPINFOHEADER, _ usage: DWORD) -> UINT {
        mark("bits-enter")
        let size = lock.withLock { () -> (Int, Int) in
            precondition(acquiredDC && createdDC && createdBitmap && !selected && dc == 102 && bitmap == 103)
            precondition(header.biHeight > 0 && header.biBitCount == 32 && header.biPlanes == 1 && header.biCompression == BI_RGB)
            precondition(start == 0 && lines == UINT(header.biHeight) && usage == DIB_RGB_COLORS)
            return (Int(header.biWidth), Int(header.biHeight))
        }
        guard let output, park(.bits) else { return 0 }
        let p = output.assumingMemoryBound(to: UInt8.self)
        for row in 0..<size.1 { // native DIB is bottom-up
            let y = size.1 - 1 - row
            for x in 0..<size.0 {
                let offset = (row * size.0 + x) * 4
                p[offset] = UInt8(x * 7 + y * 3 + 50)
                p[offset+1] = UInt8(2*x + 5*y + 11)
                p[offset+2] = UInt8(x + 23*y + 7)
                p[offset+3] = 0xA7 // undefined native alpha must not escape
            }
        }
        mark("bits-return")
        return lines
    }
    public func deleteDC(_ dc: HDC) -> Bool {
        mark("deleteDC")
        lock.withLock {
            precondition(createdDC && dc == 102)
            // Even a failed restore is safe only when the DC is destroyed first.
            createdDC = false; selected = false
        }
        return true
    }
    public func deleteObject(_ bitmap: HGDIOBJ) -> Bool {
        mark("deleteBitmap")
        lock.withLock { precondition(createdBitmap && !createdDC && !selected && bitmap == 103); createdBitmap = false }
        return true
    }
    public func releaseDC(_ dc: HDC) -> Int32 {
        mark("releaseDC")
        lock.withLock { precondition(acquiredDC && !createdDC && !createdBitmap && dc == 101); acquiredDC = false }
        return 1
    }
    public func encode(_ rgba: UnsafePointer<UInt8>?, width: Int32, height: Int32,
                       output: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?,
                       count: UnsafeMutablePointer<Int>?) -> Int32 {
        mark("encode-enter")
        precondition(resourcesAreReleased, "GDI handles escaped their synchronous lexical scope")
        guard let rgba, let output, let count else { return 2 }
        let n = Int(width * height * 4)
        let bytes = Array(UnsafeBufferPointer(start: rgba, count: n))
        lock.withLock { encodedBytes = bytes }
        guard park(.encode) else { return 2 }
        // Transfer fake codec-owned bytes through the real C/Swift ABI. The
        // payload is deliberately raw invented RGBA, NOT claimed to be a JPEG.
        guard let storage = malloc(n) else { return 2 }
        storage.copyMemory(from: rgba, byteCount: n)
        output.pointee = storage.assumingMemoryBound(to: UInt8.self)
        count.pointee = n
        lock.withLock { allocationCount += 1 }
        Self.world.own(storage, owner: self)
        mark("encode-return")
        return lock.withLock { forceCodecFailure ? 2 : 0 }
    }
    public func freeEncoded(_ p: UnsafeMutableRawPointer?) {
        guard let p else { return }
        // malloc/free need not share the thread that performed the encode.
        lock.withLock { releaseCount += 1; precondition(releaseCount <= allocationCount) }
        free(p)
    }
    public func notePNGFallback() { mark("png-fallback") }
    public func forbiddenPixelRead() -> Bool { mark("forbidden-bitblt"); return false }
}

public final class FixtureOSHub: @unchecked Sendable {
    private let lock = NSLock()
    private var state = FixtureOS()
    private var allocations: [UInt: FixtureOS] = [:]
    public func own(_ pointer: UnsafeMutableRawPointer, owner: FixtureOS) {
        lock.withLock { precondition(allocations.updateValue(owner, forKey: UInt(bitPattern: pointer)) == nil) }
    }
    public func release(_ pointer: UnsafeMutableRawPointer?) {
        guard let pointer else { return }
        let owner = lock.withLock { allocations.removeValue(forKey: UInt(bitPattern: pointer)) }
        precondition(owner != nil, "missing or double native ownership receipt")
        owner?.freeEncoded(pointer)
    }
    public var liveAllocations: Int { lock.withLock { allocations.count } }
    public func use(_ value: FixtureOS) { lock.withLock { precondition(state.resourcesAreReleased); state = value } }
    public var current: FixtureOS { lock.withLock { state } }
}

// A fake worker thread has an explicit local DPI context, not a copied TaskLocal.
public func fixtureEnterWorker(dpi: Int) { Thread.current.threadDictionary["r12-fixture-worker"] = dpi }
public func fixtureLeaveWorker() { Thread.current.threadDictionary.removeObject(forKey: "r12-fixture-worker") }
public func fixtureIsWorker() -> Bool { Thread.current.threadDictionary["r12-fixture-worker"] != nil }
public func GetThreadDpiAwarenessContext() -> Int? { Thread.current.threadDictionary["r12-fixture-worker"] as? Int ?? 3 }
public func AreDpiAwarenessContextsEqual(_ a: Int, _ b: Int) -> Bool { a == b }
public func IsIconic(_ w: HWND) -> Bool { FixtureOS.world.current.window.iconic }
public func DwmGetWindowAttribute(_ w: HWND, _ attribute: DWORD, _ output: UnsafeMutablePointer<DWORD>, _ size: DWORD) -> Int32 { output.pointee = 0; return 0 }
public func GetWindowLongPtrW(_ w: HWND, _ index: Int32) -> LONG_PTR { 0 }
public func GetDC(_ w: HWND?) -> HDC? { precondition(w == nil); return FixtureOS.world.current.getDC() }
public func CreateCompatibleDC(_ dc: HDC) -> HDC? { FixtureOS.world.current.createDC(dc) }
public func CreateCompatibleBitmap(_ dc: HDC, _ w: Int32, _ h: Int32) -> HBITMAP? { FixtureOS.world.current.createBitmap(dc, width: w, height: h) }
public func SelectObject(_ dc: HDC, _ object: HGDIOBJ) -> HGDIOBJ? { FixtureOS.world.current.select(dc, object) }
public func PrintWindow(_ window: HWND, _ dc: HDC, _ flags: UINT) -> Bool { FixtureOS.world.current.render(window, dc, flags) }
public func BitBlt(_ dest: HDC, _ x: Int32, _ y: Int32, _ w: Int32, _ h: Int32, _ source: HDC,
                   _ sourceX: Int32, _ sourceY: Int32, _ raster: DWORD) -> Bool { FixtureOS.world.current.forbiddenPixelRead() }
public func GetDIBits(_ dc: HDC, _ bitmap: HBITMAP, _ start: UINT, _ lines: UINT, _ bytes: UnsafeMutableRawPointer?,
                     _ info: UnsafeMutablePointer<BITMAPINFO>, _ usage: DWORD) -> UINT {
    FixtureOS.world.current.bits(dc, bitmap, start, lines, bytes, info.pointee.bmiHeader, usage)
}
public func DeleteDC(_ dc: HDC) -> Bool { FixtureOS.world.current.deleteDC(dc) }
public func DeleteObject(_ bitmap: HGDIOBJ) -> Bool { FixtureOS.world.current.deleteObject(bitmap) }
public func ReleaseDC(_ w: HWND?, _ dc: HDC) -> Int32 { precondition(w == nil); return FixtureOS.world.current.releaseDC(dc) }
public func GetCursorInfo(_ info: UnsafeMutablePointer<CURSORINFO>) -> Bool { preconditionFailure("No cursor reads from scoped capture") }
public func GetIconInfo(_ cursor: HCURSOR?, _ info: UnsafeMutablePointer<ICONINFO>) -> Bool { preconditionFailure("No cursor reads") }
public func DrawIconEx(_ dc: HDC, _ x: Int32, _ y: Int32, _ cursor: HCURSOR?, _ w: Int32, _ h: Int32,
                       _ step: UINT, _ brush: Int?, _ flags: UINT) -> Bool { preconditionFailure("No cursor reads") }
