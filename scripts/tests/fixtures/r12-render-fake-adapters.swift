// Fake Win32 metadata/UIA only. The driver invokes the complete staged gate
// and screen source, and the actual core/privacy/encoding ownership helpers.
import Foundation
import LumiereCore
import LumierePlatform
import WinSDK

struct WindowInfo {
    var handle: HWND
    var pid: Int32
    var frame: Rect
    var isVisible: Bool
    var appRef: AppRef
}
struct DisplayMonitors: Sendable, Equatable {
    var id: DisplayID
    var left: Int32
    var top: Int32
    var width: Int32
    var height: Int32
    var isPrimary: Bool
}

func handleValue(_ hwnd: HWND) -> Int { hwnd }
func lastWin32Error() -> Int32 { 55 }
func collectDisplays() -> [DisplayMonitors] {
    [DisplayMonitors(id: DisplayID(rawValue: 5), left: -100, top: 0, width: 200, height: 200, isPrimary: true)]
}
func foregroundWindow(matching token: Int? = nil) -> WindowInfo? {
    let state = FixtureOS.world.current.window
    guard token == nil || token == state.token else { return nil }
    return WindowInfo(handle: state.token, pid: state.pid,
        frame: Rect(x: Double(state.x), y: Double(state.y), width: Double(state.width), height: Double(state.height)),
        isVisible: state.visible, appRef: AppRef(name: state.passwordManager ? "1Password" : "Synthetic editor", pid: state.pid))
}
func collectWindows() -> [WindowInfo] {
    let os = FixtureOS.world.current
    os.metadata()
    guard let window = foregroundWindow() else { return [] }
    if os.ambiguousWindow {
        var another = window; another.handle += 1
        return [window, another]
    }
    return [window]
}
func captureCandidates(pid: Int32, in windows: [WindowInfo]) -> [WindowInfo] {
    windows.filter { $0.pid == pid && $0.isVisible && !IsIconic($0.handle)
        && $0.frame.size.width > 0 && $0.frame.size.height > 0 }
}
enum WindowsInteractiveDesktop {
    static func requireCurrent() throws {
        try Task.checkCancellation()
        guard FixtureOS.world.current.desktop else { throw LumiereError.invalidInput("synthetic desktop unavailable") }
    }
}

final class WindowsAccessibilityReader: @unchecked Sendable {
    enum Evidence: Equatable, Sendable { case matching, missingBefore, changedAfter, wrongWindow, truncated, secureWithoutIndependentRect }
    let ownProcessIDs: Set<Int32> = [999]
    let evidence: Evidence
    let admitted: WindowCaptureIdentity
    private let lock = NSLock()
    private var reads: [Int] = []
    init(evidence: Evidence = .matching, window: FixtureWindow = FixtureWindow()) {
        admitted = WindowCaptureIdentity(pid: window.pid, token: window.token,
            frame: Rect(x: Double(window.x), y: Double(window.y), width: Double(window.width), height: Double(window.height)))
        self.evidence = evidence
    }
    var masksRead: Int { lock.withLock { reads.count } }
    func snapshot(_ query: AccessibilityQuery, selectedWindow: Int?, readAllowed: (@Sendable () -> Bool)?,
                  includePrivacyMaskEvidence: Bool = false) async throws -> AccessibilitySnapshot {
        try Task.checkCancellation()
        guard readAllowed?() ?? true else { throw CancellationError() }
        precondition(selectedWindow == admitted.token && query.app?.pid == admitted.pid)
        precondition(query.maxElements == 400 && query.maxDepth == 12 && !query.interactiveOnly && query.includeOffscreen && includePrivacyMaskEvidence)
        let ordinal = lock.withLock { reads.append(selectedWindow!); return reads.count }
        guard evidence != .missingBefore else { throw LumiereError.invalidInput("synthetic missing privacy evidence") }
        let app = AppRef(name: "Synthetic editor", pid: admitted.pid)
        let root = ScreenElement(id: ElementID(rawValue: "root"), role: .window, rawRole: "Window", frame: admitted.frame, app: app)
        let secure = ScreenElement(id: ElementID(rawValue: "secure"), role: .textField, rawRole: "Edit", subrole: "AXSecureTextField",
            frame: Rect(x: admitted.frame.minX + 2, y: admitted.frame.minY + 2, width: 2, height: 2), depth: 1, app: app)
        var mask = secure.frame!
        if evidence == .changedAfter && ordinal > 1 { mask.origin.x += 1 }
        var tree = AccessibilitySnapshot(app: app, elements: [root, secure], capturedAt: Date())
        tree.windowCaptureIdentity = evidence == .wrongWindow
            ? WindowCaptureIdentity(pid: admitted.pid, token: admitted.token + 1, frame: admitted.frame) : admitted
        tree.truncated = evidence == .truncated
        if evidence != .secureWithoutIndependentRect { tree.nativePrivacyMaskBounds = [secure.id: mask] }
        guard readAllowed?() ?? true else { throw CancellationError() }
        return tree
    }
}

@_cdecl("r12_fixture_encode")
func r12_fixture_encode(_ bytes: UnsafePointer<UInt8>?, _ width: Int32, _ height: Int32,
                        _ out: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?,
                        _ count: UnsafeMutablePointer<Int>?) -> Int32 {
    FixtureOS.world.current.encode(bytes, width: width, height: height, output: out, count: count)
}
@_cdecl("r12_fixture_release")
func r12_fixture_release(_ p: UnsafeMutableRawPointer?) { FixtureOS.world.release(p) }

// Instrument only the fallback call boundary. The build script copies the
// real encoder into a temp file and changes its type name, not its algorithm.
enum PNGEncoder {
    static func encodeRGBA(width: Int, height: Int, rgba: [UInt8]) -> Data? {
        FixtureOS.world.current.notePNGFallback()
        return FixtureRealPNGEncoder.encodeRGBA(width: width, height: height, rgba: rgba)
    }
}
