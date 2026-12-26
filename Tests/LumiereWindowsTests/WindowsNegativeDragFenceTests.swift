import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereWindows

@Suite("Windows negative-coordinate drag stop (no native input)")
struct WindowsNegativeDragFenceTests {
    private final class Trace: @unchecked Sendable {
        private let lock = NSLock()
        private var moves: [InputPrimitive] = []
        func append(_ primitive: InputPrimitive) { lock.withLock { moves.append(primitive) } }
        var values: [InputPrimitive] { lock.withLock { moves } }
    }

    @Test("Stop before or after a negative-coordinate down never dispatches the next leg")
    func stopsWithoutMovingToDestination() async throws {
        let start = Point(x: -1050, y: 180), end = Point(x: -920, y: 180)
        for alreadyDown in [false, true] {
            let trace = Trace()
            let stopped = try await Task {
                // In the after-down case only, record the existing successful down.
                if alreadyDown {
                    try await WindowsInputDriver.dispatchCancellable(.mouseDown(button: .left, at: start),
                        beforeVolumeKey: {}, dispatch: { trace.append($0) })
                }
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    try await WindowsInputDriver.dispatchCancellable(.moveMouse(to: end),
                        beforeVolumeKey: {}, dispatch: { trace.append($0) })
                    return false
                } catch is CancellationError {
                    if alreadyDown {
                        var releases: [MouseButton] = []
                        let released = WindowsInputDriver.finishCancelledDrag(button: .left) { releases.append($0) }
                        #expect(released && releases == [.left])
                    }
                    return true
                }
            }.value
            #expect(stopped)
            #expect(trace.values == (alreadyDown ? [.mouseDown(button: .left, at: start)] : []))
        }
    }
}