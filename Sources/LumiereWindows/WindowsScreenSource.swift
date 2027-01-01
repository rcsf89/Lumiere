import Foundation
import WinSDK
import LumiereCore
import LumierePlatform

/// What shows on screen of the windows of password managers: painted over in every picture. What another window covers is
/// left alone, unless that window may be see-through.
func passwordManagerRects() -> [Rect] {
    let windows = collectWindows().filter { $0.isVisible && !IsIconic($0.handle) }
    // Front to back: `covers` is what is in front of the window being looked at.
    var covers: [Rect] = [], shown: [Rect] = []
    for window in windows where window.frame.size.width > 0 && window.frame.size.height > 0 {
        let app = window.appRef
        if KnownApplications.isPasswordManager(app.bundleID, name: app.name) {
            shown += covers.reduce([window.frame]) { left, cover in left.flatMap { uncovered($0, by: cover) } }
        } else {
            var cloaked: DWORD = 0
            _ = DwmGetWindowAttribute(window.handle, DWORD(DWMWA_CLOAKED.rawValue), &cloaked, DWORD(MemoryLayout<DWORD>.size))
            let isLayered = GetWindowLongPtrW(window.handle, GWL_EXSTYLE) & LONG_PTR(WS_EX_LAYERED) != 0
            if cloaked == 0, !isLayered { covers.append(window.frame) }
        }
    }
    return shown
}

/// The parts of `rect` outside `cover`.
func uncovered(_ rect: Rect, by cover: Rect) -> [Rect] {
    guard let common = rect.intersection(cover), common.size.width > 0, common.size.height > 0 else { return [rect] }
    return [
        Rect(x: rect.minX, y: rect.minY, width: rect.size.width, height: common.minY - rect.minY),
        Rect(x: rect.minX, y: common.maxY, width: rect.size.width, height: rect.maxY - common.maxY),
        Rect(x: rect.minX, y: common.minY, width: common.minX - rect.minX, height: common.size.height),
        Rect(x: common.maxX, y: common.minY, width: rect.maxX - common.maxX, height: common.size.height),
    ].filter { $0.size.width > 0 && $0.size.height > 0 }
}
import CWinNative

/// Utilities also used by the manual CLI; only an absent option means unscoped.
public enum WindowsCaptureScope {
    public static func positiveOption(_ flag: String, in args: [String]) throws -> UInt32? {
        guard !args.contains(where: { $0.hasPrefix(flag + "=") }) else {
            throw LumiereError.invalidInput("Use " + flag + " followed by a positive integer.")
        }
        let indices = args.indices.filter { args[$0] == flag }
        guard let i = indices.first else { return nil }
        guard indices.count == 1, i + 1 < args.count, !args[i + 1].isEmpty,
              args[i + 1].utf8.allSatisfy({ (48...57).contains($0) }),
              let value = UInt32(args[i + 1]), value > 0 else {
            throw LumiereError.invalidInput("Missing, invalid or duplicate value for " + flag)
        }
        return value
    }

    /// The agent also sends UI Automation text. There is no monitor-scoped UIA tree yet.
    /// Screenshot-only calls may select a monitor; a run must never silently include UIA from another one.
    public static func validateAgentDisplay(_ display: DisplayID?) throws {
        guard display == nil else {
            throw LumiereError.invalidInput("run cannot constrain accessibility text to a display. Use screenshot --display for an image or run --app-pid for an individual window.")
        }
    }

    /// Convert screenshot pixels to desktop coordinates. Rounding the downscaled height can make
    /// the two axes slightly different. The caller must reject points outside the encoded image.
    public static func desktopPoint(_ point: Point, rect: Rect, pixelWidth: Int, pixelHeight: Int) -> Point {
        Point(x: rect.origin.x + point.x * rect.size.width / Double(pixelWidth),
              y: rect.origin.y + point.y * rect.size.height / Double(pixelHeight))
    }

    public static func containsPixel(_ point: Point, width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && point.x.isFinite && point.y.isFinite
            && point.x >= 0 && point.y >= 0 && point.x < Double(width) && point.y < Double(height)
    }
}

/// Identity and desktop geometry observed before reading any redaction rectangles.
public struct WindowsWindowObservation: Equatable, Sendable {
    public let pid: Int32
    public let token: Int
    public let frame: Rect

    var captureIdentity: WindowCaptureIdentity {
        WindowCaptureIdentity(pid: pid, token: token, frame: frame)
    }

    func requireSame(as current: Self) throws {
        guard self == current else {
            throw LumiereError.invalidInput("The selected window changed during observation; the frame was discarded.")
        }
    }
}

/// Pure policy, shared by live capture and deterministic tests. A scope is not a hint.
enum WindowsScopeSelection {
    /// Encoding can outlast the authorisation. An obsolete candidate is never returned,
    /// even if this call happens to be the caller's final attempt.
    static func encoded<Frame>(_ make: () throws -> Frame, verify: () throws -> Void) throws -> Frame {
        try verify()
        let frame = try make()
        try verify()
        return frame
    }

    static func monitor(_ requested: DisplayID?, in monitors: [DisplayMonitors]) throws -> DisplayMonitors {
        if let requested {
            let matches = monitors.filter { $0.id == requested }
            guard requested.rawValue != 0, matches.count == 1, let match = matches.first else {
                throw LumiereError.invalidInput("Selected display is missing or ambiguous; obtain its current ID from probe.")
            }
            return match
        }
        guard let display = monitors.first(where: { $0.isPrimary }) ?? monitors.first else {
            throw LumiereError.invalidInput("No display is available.")
        }
        return display
    }

    static func window(_ candidates: [Int], pinned: Int?) throws -> Int {
        guard candidates.count == 1, let only = candidates.first, pinned == nil || pinned == only else {
            throw LumiereError.invalidInput("The selected process has no unique unchanged visible window; capture stopped.")
        }
        return only
    }
}

/// Screen capture on Windows via GDI `BitBlt` + `GetDIBits`, encoded with
/// WIC (PNG/JPEG). Points are pixels: the frame size is the encoded image
/// size before any `maxDimension` downscale, and `scale` is the ratio
/// between the two. Secure-field rects from `secureRectsProvider` (or the
/// `maskRects` argument of `captureWindow`) are painted opaque before
/// encoding so credentials never reach a provider.
public final class WindowsScreenSource: ScreenSource, @unchecked Sendable {
    private struct RawCapture {
        var rgba: [UInt8]
        var width: Int
        var height: Int
        var displayID: DisplayID
        var originX: Int32
        var originY: Int32
        var fullWidth: Int32
        var fullHeight: Int32
    }

    private let lock = NSLock()
    private var activity: CaptureActivity = .idle
    private var nextFrameID: UInt64 = 1
    private var pinnedWindows: [Int32: Int] = [:]

    /// Screen-space rectangles (secure text fields) painted opaque into
    /// every captured frame before downscale/encoding.
    public var secureRectsProvider: (@Sendable () -> [Rect])?

    private let protectedFrameProvider: (@Sendable (CaptureConfiguration) async throws -> ScreenFrame)?
    private let protectedDispatchCheck: (@Sendable (VerifiedWindowCapture) -> Bool)?
    private let protectedCaptureAllowed: (@Sendable () -> Bool)?

    public var isCaptureAllowed: Bool { protectedCaptureAllowed?() ?? true }
    public var requiresVerifiedWindowCapture: Bool { protectedFrameProvider != nil }
    public func maySendVerifiedWindowCapture(_ capture: VerifiedWindowCapture) -> Bool {
        isCaptureAllowed && WindowsLiveVisionPass.permits(capture, in: WindowsLiveVisionPass.current)
            && protectedDispatchCheck?(capture) == true
    }

    public init(secureRectsProvider: (@Sendable () -> [Rect])? = nil) {
        self.secureRectsProvider = secureRectsProvider
        self.protectedFrameProvider = nil
        self.protectedDispatchCheck = nil
        self.protectedCaptureAllowed = nil
    }

    /// The GUI must never drop into unscoped BitBlt if redaction coverage is unavailable.
    init(protectedFrameProvider: @escaping @Sendable (CaptureConfiguration) async throws -> ScreenFrame,
         protectedDispatchCheck: @escaping @Sendable (VerifiedWindowCapture) -> Bool,
         protectedCaptureAllowed: @escaping @Sendable () -> Bool) {
        self.protectedFrameProvider = protectedFrameProvider
        self.protectedDispatchCheck = protectedDispatchCheck
        self.protectedCaptureAllowed = protectedCaptureAllowed
    }

    public func displays() async throws -> [DisplayInfo] {
        let monitors = collectDisplays()
        return monitors.enumerated().map { index, monitor in
            DisplayInfo(
                id: monitor.id,
                frame: Rect(x: Double(monitor.left), y: Double(monitor.top), width: Double(monitor.width), height: Double(monitor.height)),
                scale: 1,
                isMain: monitor.isPrimary || (index == 0 && !monitors.contains(where: { $0.isPrimary }))
            )
        }
    }

    public func capture(_ config: CaptureConfiguration) async throws -> ScreenFrame {
        if let protectedFrameProvider {
            guard isCaptureAllowed else { throw WindowsCaptureGate.unavailable }
            var frame = try await protectedFrameProvider(config)
            guard let capture = frame.verifiedWindowCapture, maySendVerifiedWindowCapture(capture) else {
                throw WindowsCaptureGate.unavailable
            }
            if let live = WindowsLiveVisionPass.current, !WindowsLiveVisionPass.sampling,
               (1...1024).contains(config.maxDimension),
               live.proof.window.frame.size.width * live.proof.window.frame.size.height <= 9_000_000,
               let baseline = WindowsVisualStamp(frame.image.data) {
                live.begin(baseline: baseline) { [weak self] in
                    guard let self, self.isCaptureAllowed, live.isCurrent else { return nil }
                    // Same format, size, verified before/after masks and fresh dispatch proof.
                    // No frame is retained across another sample; its bytes stop at the digest.
                    let next = try await protectedFrameProvider(config)
                    guard let proof = next.verifiedWindowCapture, live.accepts(proof),
                          self.maySendVerifiedWindowCapture(proof) else { return nil }
                    return WindowsVisualStamp(next.image.data)
                }
            }
            frame.id = lock.withLock { let id = nextFrameID; nextFrameID &+= 1; return id }
            return frame
        }
        let raw = try captureRaw(config)
        return try finishDisplayFrame(raw, config: config, changeRatio: nil)
    }

    public func frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                var previous: [UInt8]?
                do {
                    while !Task.isCancelled {
                        if protectedFrameProvider != nil {
                            // Only the protected path may produce a GUI frame, even in a stream.
                            let frame = try await capture(config)
                            try Task.checkCancellation()
                            continuation.yield(frame)
                            try await sleep(for: config)
                            continue
                        }
                        let raw = try captureRaw(config)
                        var ratio: Double?
                        if let prior = previous {
                            ratio = Self.sampledChangeRatio(prior, raw.rgba)
                            if let ratio, ratio < config.changeThreshold {
                                previous = raw.rgba
                                try await sleep(for: config)
                                continue
                            }
                        }
                        previous = raw.rgba
                        continuation.yield(try finishDisplayFrame(raw, config: config, changeRatio: ratio))
                        try await sleep(for: config)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func setActivity(_ level: CaptureActivity) async {
        lock.withLock { activity = level }
    }

    private func currentActivity() -> CaptureActivity {
        lock.withLock { activity }
    }

    private func sleep(for config: CaptureConfiguration) async throws {
        let fps = currentActivity() == .active ? config.activeFPS : config.idleFPS
        let seconds = fps > 0 ? 1.0 / fps : 0.25
        try await Task.sleep(nanoseconds: UInt64(min(seconds, 5) * 1_000_000_000))
    }

    private func makeFrame(_ raw: RawCapture, config: CaptureConfiguration, changeRatio: Double?,
                           verifyLifetime: () throws -> Void = {}) throws -> ScreenFrame {
        try verifyLifetime()
        guard let (rgba, width, height) = WindowsPixelPrivacy.downscaled(raw.rgba, width: raw.width,
                       height: raw.height, maxDimension: config.maxDimension) else { throw WindowsCaptureGate.unavailable }
        try verifyLifetime()
        let (payload, mimeType) = try Self.encode(rgba: rgba, width: width, height: height, format: config.format,
                                                  verifyLifetime: verifyLifetime)
        try verifyLifetime()
        let id = lock.withLock { () -> UInt64 in
            let current = nextFrameID
            nextFrameID += 1
            return current
        }
        return ScreenFrame(
            id: id,
            display: raw.displayID,
            capturedAt: Date(),
            frameInPoints: Rect(x: Double(raw.originX), y: Double(raw.originY), width: Double(raw.fullWidth), height: Double(raw.fullHeight)),
            scale: raw.fullWidth > 0 ? Double(width) / Double(raw.fullWidth) : 1,
            image: ImagePayload(data: payload, mimeType: mimeType, pixelWidth: width, pixelHeight: height),
            changeRatio: changeRatio
        )
    }

    /// Encodes RGBA8 pixels through WIC; PNG falls back to the in-tree
    /// encoder when WIC fails, and a failed JPEG degrades to PNG rather
    /// than emitting an empty payload.
    private static func encode(rgba: [UInt8], width: Int, height: Int, format: CaptureFormat,
                               verifyLifetime: () throws -> Void = {}) throws -> (Data, String) {
        guard let footprint = WindowsPixelFootprint(width: width, height: height, originX: 0, originY: 0),
              footprint.fitsNativeCaptureBudget, footprint.byteCount == rgba.count else { throw WindowsCaptureGate.unavailable }
        let (wicFormat, mimeType, quality): (Int32, String, Float) = switch format {
        case .jpeg(let requested): (1, "image/jpeg", Float(requested))
        case .png: (0, "image/png", 0)
        }
        var outData: UnsafeMutablePointer<UInt8>?
        var outSize = 0
        let status = try rgba.withUnsafeBufferPointer { buffer in
            try verifyLifetime()
            return lumiere_win_encode_image(
                buffer.baseAddress, Int32(width), Int32(height), wicFormat, quality, &outData, &outSize
            )
        }
        let owned = NativeEncodedImageBytes.take(status: status, buffer: &outData, count: outSize,
                                                 release: { lumiere_win_free($0) })
        // If a non-cooperative codec finishes after Stop/deadline, consume
        // and release its exact native buffer. Never encode a late fallback.
        try verifyLifetime()
        if let data = owned { return (data, mimeType) }
        guard let png = PNGEncoder.encodeRGBA(width: width, height: height, rgba: rgba) else { throw WindowsCaptureGate.unavailable }
        try verifyLifetime()
        return (png, "image/png")
    }

    /// Paint physical screen rectangles into an RGBA8 buffer. A false result
    /// means no image may be encoded; the supplied buffer is already purged.
    @discardableResult
    public static func maskRects(_ rects: [Rect], in rgba: inout [UInt8], width: Int, height: Int, originX: Int32, originY: Int32) -> Bool {
        do {
            try WindowsPixelPrivacy.paint(rects, in: &rgba, width: width, height: height,
                                          originX: originX, originY: originY, policy: .display)
            return true
        } catch { return false }
    }

    private func finishDisplayFrame(_ raw: RawCapture, config: CaptureConfiguration, changeRatio: Double?) throws -> ScreenFrame {
        try WindowsScopeSelection.encoded({ try makeFrame(raw, config: config, changeRatio: changeRatio) }) {
            try WindowsInteractiveDesktop.requireCurrent()
            let now = try WindowsScopeSelection.monitor(config.display, in: collectDisplays())
            guard now.id == raw.displayID, now.left == raw.originX, now.top == raw.originY,
                  now.width == raw.fullWidth, now.height == raw.fullHeight else {
                throw LumiereError.invalidInput("Display layout changed during capture.")
            }
        }
    }

    private func captureRaw(_ config: CaptureConfiguration) throws -> RawCapture {
        let monitors = collectDisplays()
        let monitor = try WindowsScopeSelection.monitor(config.display, in: monitors)
        let width = Int(monitor.width)
        let height = Int(monitor.height)
        guard width > 0, height > 0 else {
            throw LumiereError.system(operation: "capture.emptyDisplay", code: 0)
        }
        var raw = try captureRawRect(
            originX: monitor.left, originY: monitor.top,
            width32: monitor.width, height32: monitor.height,
            displayID: monitor.id, showsCursor: config.showsCursor
        )
        if let requested = config.display {
            // BitBlt samples a desktop rectangle. Drop the pixels if Windows changed that mapping mid-capture.
            let now = try WindowsScopeSelection.monitor(requested, in: collectDisplays())
            guard now == monitor else { throw LumiereError.invalidInput("Display layout changed during capture.") }
        }
        if let provider = secureRectsProvider {
            let rects = provider()
            if !rects.isEmpty {
                guard Self.maskRects(rects, in: &raw.rgba, width: raw.width, height: raw.height,
                                     originX: raw.originX, originY: raw.originY) else { throw WindowsCaptureGate.unavailable }
            }
        }
        return raw
    }

    /// Captures only one window's rectangle. Scoped (--app-pid) runs use
    /// this so a provider never receives the rest of the monitor.
    public func captureWindow(pid: Int32, maxDimension: Int, format: CaptureFormat = .png, maskRects: [Rect] = [],
                              observation: WindowsWindowObservation? = nil) throws -> ScreenFrame {
        try captureWindow(pid: pid, maxDimension: maxDimension, format: format, maskRects: maskRects,
                          observation: observation, verifyPermit: {})
    }

    /// Protected callers retain their original admission right to the native
    /// rendering boundary, after allocation and immediately before PrintWindow.
    func captureWindow(pid: Int32, maxDimension: Int, format: CaptureFormat, maskRects: [Rect],
                       observation: WindowsWindowObservation?, verifyPermit: () throws -> Void,
                       verifyLifetime: () throws -> Void = {}) throws -> ScreenFrame {
        try verifyLifetime()
        try verifyPermit()
        let window = try scopedWindow(pid: pid)
        let atCapture = WindowsWindowObservation(pid: pid, token: handleValue(window.handle), frame: window.frame)
        if let observation { try observation.requireSame(as: atCapture) }
        guard let footprint = WindowsPixelFootprint(frame: atCapture.frame), footprint.fitsNativeCaptureBudget
        else { throw WindowsCaptureGate.unavailable }
        try verifyLifetime()
        let monitors = collectDisplays()
        let center = window.frame.center
        guard let monitor = monitors.first(where: {
            center.x >= Double($0.left) && center.x < Double($0.left) + Double($0.width)
                && center.y >= Double($0.top) && center.y < Double($0.top) + Double($0.height)
        }) else { throw LumiereError.invalidInput("The selected window is not on an available display.") }
        var raw = try captureRawRect(
            originX: footprint.originX, originY: footprint.originY,
            width32: Int32(footprint.width), height32: Int32(footprint.height),
            displayID: monitor.id,
            window: window.handle, verifyPermit: {
                try verifyLifetime()
                try self.validateWindow(atCapture)
                try verifyPermit()
            }, verifyLifetime: verifyLifetime
        )
        try verifyLifetime()
        try validateWindow(atCapture)
        try verifyPermit()
        guard WindowsPixelFootprint(width: raw.width, height: raw.height, originX: raw.originX, originY: raw.originY) == footprint
        else { throw WindowsCaptureGate.unavailable }
        try verifyLifetime()
        do {
            try WindowsPixelPrivacy.paint(maskRects, in: &raw.rgba, width: raw.width, height: raw.height,
                                          originX: raw.originX, originY: raw.originY, policy: .verifiedWindow)
        } catch { throw WindowsCaptureGate.unavailable }
        let config = CaptureConfiguration(display: nil, maxDimension: maxDimension, format: format, idleFPS: 1, activeFPS: 2, changeThreshold: 0, excludeOwnWindows: false, showsCursor: false)
        return try WindowsScopeSelection.encoded({
            try makeFrame(raw, config: config, changeRatio: nil, verifyLifetime: verifyLifetime)
        }) {
            try verifyLifetime()
            try validateWindow(atCapture)
            try verifyPermit()
        }
    }

    /// Both the image and its UIA tree must refer to this same window. Multiple windows do not
    /// imply consent to the largest. Reopening the app requires a fresh capture session.
    private func scopedWindow(pid: Int32) throws -> WindowInfo {
        try WindowsInteractiveDesktop.requireCurrent()
        let windows = captureCandidates(pid: pid, in: collectWindows())
        let candidate = try lock.withLock {
            let token = try WindowsScopeSelection.window(windows.map { handleValue($0.handle) }, pinned: pinnedWindows[pid])
            pinnedWindows[pid] = token
            return token
        }
        guard let window = windows.first(where: { handleValue($0.handle) == candidate }) else {
            throw LumiereError.invalidInput("The selected window is no longer available.")
        }
        return window
    }

    /// Bind one observation before UIA/masking; keep it through capture, saving and dispatch.
    public func beginWindowObservation(pid: Int32) throws -> WindowsWindowObservation {
        let window = try scopedWindow(pid: pid)
        return WindowsWindowObservation(pid: pid, token: handleValue(window.handle), frame: window.frame)
    }

    public func validateWindow(_ observation: WindowsWindowObservation) throws {
        try observation.requireSame(as: beginWindowObservation(pid: observation.pid))
    }

    private func captureRawRect(originX: Int32, originY: Int32, width32: Int32, height32: Int32, displayID: DisplayID,
                                window: HWND? = nil, showsCursor: Bool = false,
                                verifyPermit: () throws -> Void = {},
                                verifyLifetime: () throws -> Void = {}) throws -> RawCapture {
        let width = Int(width32)
        let height = Int(height32)
        guard let footprint = WindowsPixelFootprint(width: width, height: height, originX: originX, originY: originY),
              footprint.fitsNativeCaptureBudget else { throw WindowsCaptureGate.unavailable }
        try verifyLifetime()
        try WindowsInteractiveDesktop.requireCurrent()
        try verifyLifetime()
        guard let screenDC = GetDC(nil) else {
            throw LumiereError.system(operation: "capture.getDC", code: lastWin32Error())
        }
        defer { _ = ReleaseDC(nil, screenDC) }
        try verifyLifetime()
        guard let memoryDC = CreateCompatibleDC(screenDC) else {
            throw LumiereError.system(operation: "capture.createDC", code: lastWin32Error())
        }
        guard let bitmap = CreateCompatibleBitmap(screenDC, Int32(width), Int32(height)) else {
            let code = lastWin32Error()
            _ = DeleteDC(memoryDC)
            throw LumiereError.system(operation: "capture.createBitmap", code: code)
        }
        // The helper restores the original bitmap on every path. Even if
        // restoration itself failed, destroy the DC before freeing our bitmap.
        defer { _ = DeleteDC(memoryDC); _ = DeleteObject(bitmap) }
        var rgba = try WindowsCaptureLifetime.renderAndRead(select: {
            try verifyLifetime()
            guard let previous = SelectObject(memoryDC, bitmap) else {
                throw LumiereError.system(operation: "capture.selectBitmap", code: lastWin32Error())
            }
            return previous
        }, restore: { previous in
            guard SelectObject(memoryDC, previous) != nil else {
                throw LumiereError.system(operation: "capture.restoreBitmap", code: lastWin32Error())
            }
        }, verify: {
            try verifyLifetime()
            try Task.checkCancellation()
            try WindowsInteractiveDesktop.requireCurrent()
            try verifyPermit()
            try verifyLifetime()
        }, render: {
            try verifyLifetime()
            if let window {
                // Only this window's content: no BitBlt fallback on failure.
                guard PrintWindow(window, memoryDC, 0x2) else {
                    throw LumiereError.system(operation: "capture.printWindow", code: lastWin32Error())
                }
            } else {
                guard BitBlt(memoryDC, 0, 0, Int32(width), Int32(height), screenDC, originX, originY, DWORD(SRCCOPY)) else {
                    throw LumiereError.system(operation: "capture.bitBlt", code: lastWin32Error())
                }
            }
            try verifyLifetime()
            if showsCursor { Self.drawCursor(into: memoryDC, originX: originX, originY: originY) }
        }, read: {
            var info = BITMAPINFO()
            info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
            info.bmiHeader.biWidth = Int32(width)
            info.bmiHeader.biHeight = Int32(height) // positive: bottom-up rows
            info.bmiHeader.biPlanes = 1
            info.bmiHeader.biBitCount = 32
            info.bmiHeader.biCompression = DWORD(BI_RGB)
            var bgra = [UInt8](repeating: 0, count: footprint.byteCount)
            let lines = try bgra.withUnsafeMutableBufferPointer { buffer in
                // The raw allocation can take time after the preceding full
                // window check; do not begin a read for an expired caller.
                try verifyLifetime()
                return GetDIBits(memoryDC, bitmap, 0, DWORD(height), buffer.baseAddress, &info, DWORD(DIB_RGB_COLORS))
            }
            guard lines == UINT(height) else {
                throw LumiereError.system(operation: "capture.getDIBits", code: lastWin32Error())
            }
            return bgra
        })

        try verifyLifetime()
        // A 32-bpp bottom-up DIB has exactly width*4 bytes per row. Reuse its
        // unique local storage; GDI alpha is undefined and must become opaque.
        guard WindowsGDIRowConversion.makeTopDownOpaqueRGBA(&rgba, width: width, height: height) else {
            throw WindowsCaptureGate.unavailable
        }
        try verifyLifetime()
        return RawCapture(
            rgba: rgba, width: width, height: height, displayID: displayID,
            originX: originX, originY: originY, fullWidth: width32, fullHeight: height32
        )
    }

    /// Draws the system cursor onto the capture DC, offset so its hotspot
    /// lands on the cursor's screen position relative to the capture origin.
    private static func drawCursor(into dc: HDC, originX: Int32, originY: Int32) {
        var info = CURSORINFO()
        info.cbSize = DWORD(MemoryLayout<CURSORINFO>.size)
        guard GetCursorInfo(&info), info.flags == DWORD(CURSOR_SHOWING) else { return }
        var icon = ICONINFO()
        guard GetIconInfo(info.hCursor, &icon) else { return }
        defer {
            if let mask = icon.hbmMask { _ = DeleteObject(mask) }
            if let color = icon.hbmColor { _ = DeleteObject(color) }
        }
        let x = Int(info.ptScreenPos.x) - Int(originX) - Int(icon.xHotspot)
        let y = Int(info.ptScreenPos.y) - Int(originY) - Int(icon.yHotspot)
        _ = DrawIconEx(dc, Int32(x), Int32(y), info.hCursor, 0, 0, 0, nil, DWORD(DI_NORMAL))
    }

    private static func sampledChangeRatio(_ previous: [UInt8], _ current: [UInt8]) -> Double {
        guard previous.count == current.count, !current.isEmpty else { return 1 }
        var sampled = 0
        var changed = 0
        var index = 0
        while index < current.count {
            sampled += 1
            if previous[index] != current[index] { changed += 1 }
            index += 251
        }
        return sampled > 0 ? Double(changed) / Double(sampled) : 0
    }
}
