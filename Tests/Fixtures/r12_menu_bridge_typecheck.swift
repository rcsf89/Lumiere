// Host stand-ins solely for Linux type checking. Production menu API, its C
// ABI and the actual production admission/worker routines are supplied by
// the offline checker. These stand-ins are not Windows qualification.
import Foundation
import CWinUIA
public enum ElementRole: Sendable { case menuItem, menu, menuBar, other }
public struct ElementID: Sendable, Hashable { let rawValue: String }
public struct AppRef: Sendable { let pid: Int32; let bundleID: String?; let name: String }
public struct Size: Sendable, Hashable { let width,height: Double }
public struct Rect: Sendable, Hashable {
    let minX,minY,maxX,maxY: Double; let size: Size
    var center: (Double,Double) { ((minX+maxX)/2, (minY+maxY)/2) }
    func contains(_ point: (Double,Double)) -> Bool {
        (minX...maxX).contains(point.0) && (minY...maxY).contains(point.1)
    }
}
public struct ScreenElement: Sendable {
    let id: ElementID; let role: ElementRole; let rawRole: String; let subrole,title,label,help,placeholder: String?
    let frame: Rect?; let app: AppRef?; let actions: [String]; let isEnabled: Bool
    var parent: ElementID? = nil
}
public struct WindowCaptureIdentity: Sendable, Hashable {
    let pid: Int32, token: Int
    var frame = Rect(minX: 0, minY: 0, maxX: 640, maxY: 480, size: .init(width: 640, height: 480))
}
public struct ActionWindowEvidence: Sendable { let identity: WindowCaptureIdentity; let rootElement: ElementID? }
enum ActionWindowContext { @TaskLocal static var current: ActionWindowEvidence? }
enum InputDispatchRefusal: Error { case windowChanged }
enum WindowsInteractiveDesktop {
    static func requireCurrent() throws {}
    static func isCurrent() -> Bool { true }
}
func isExactForegroundWindow(_ w: WindowCaptureIdentity) -> Bool { true }
enum KnownApplications { static func isPasswordManager(_ id: String?, name: String) -> Bool { false } }
enum UnverifiedUndoPolicy { static func isHistoryControl(_ e: ScreenElement) -> Bool { false } }
enum WrittenFieldReading { static func isSecure(rawRole: String, subrole: String?) -> Bool { false } }
public struct WindowsInputHostPolicy: Sendable { func validateActionWindow() throws {}; func authorize(pointer: Bool) throws {} }
final class WindowsInputActionLease: @unchecked Sendable { func verify() throws {} }
public typealias WindowsAccessibilityReader = Bridge
extension AppRef { init(name: String, pid: Int32) { self.init(pid: pid, bundleID:nil, name:name) } }
extension ScreenElement {
    init(id: ElementID, role: ElementRole, rawRole: String, subrole: String?, title: String, help: String?,
         frame: Rect, parent: ElementID, app: AppRef) {
        self.init(id:id,role:role,rawRole:rawRole,subrole:subrole,title:title,label:nil,help:help,placeholder:nil,
                  frame:frame,app:app,actions:[],isEnabled:true,parent:parent)
    }
}
struct WindowsWindowObservation: Equatable, Sendable {
    let pid: Int32, token: Int, frame: Rect
    var captureIdentity: WindowCaptureIdentity { .init(pid: pid, token: token) }
}
struct ForegroundFixture: Sendable { let pid: Int32, handle: Int, frame: Rect, isVisible: Bool }
func foregroundWindow() -> ForegroundFixture? { nil }
func IsIconic(_ handle: Int) -> Bool { false }
func handleValue(_ handle: Int) -> Int { handle }
enum ScreenIntentResolver { static func normalizedName(_ label: String) -> String { label.lowercased() } }
enum ElementIdentity { static func mismatch(approved: ScreenElement, live: ScreenElement) -> String? { nil } }
enum SurfaceClassifier { static func isSecureTextField(_ target: ScreenElement) -> Bool { false } }
struct AccessibilityQuery: Sendable { let app: AppRef; let maxElements, maxDepth: Int; let interactiveOnly, includeOffscreen: Bool }
struct SnapshotFixture: Sendable { let windowCaptureIdentity: WindowCaptureIdentity?; let truncated: Bool; let elements: [ScreenElement] }
extension Bridge {
    var ownProcessIDs: Set<Int32> { [] }
    func snapshot(_ query: AccessibilityQuery, selectedWindow: Int?, readAllowed: @Sendable () -> Bool, until: ContinuousClock.Instant) async throws -> SnapshotFixture {
        preconditionFailure("An unqualified routing call must not read the desktop")
    }
}
