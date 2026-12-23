import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesWindows

@Suite("Windows GUI native dispatch cancellation")
struct WindowsGUIStopFenceTests {
    private enum UnexpectedDispatch: Error { case input }

    @Test("Cancellation during volume restoration refuses a native key")
    func stopWhileVolumeRestores() async throws {
        let volumeKey = try KeyCombo(key: "volume-up")
        let stopped = await Task {
            do {
                try await WindowsInputDriver.dispatchCancellable(.press(volumeKey),
                    beforeVolumeKey: { withUnsafeCurrentTask { $0?.cancel() } },
                    dispatch: { _ in throw UnexpectedDispatch.input })
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }.value
        #expect(stopped)
    }

    @Test("An already cancelled turn never reaches the primitive dispatch")
    func cancelledBeforeDispatch() async {
        let stopped = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try await WindowsInputDriver.dispatchCancellable(.mouseDown(button: .left, at: Point(x: 0, y: 0)),
                    beforeVolumeKey: {}, dispatch: { _ in throw UnexpectedDispatch.input })
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }.value
        #expect(stopped)
    }

    @Test("Cancelled Windows drag requests exactly one release of its original button")
    func releaseOnly() {
        var buttons: [MouseButton] = []
        #expect(WindowsInputDriver.finishCancelledDrag(button: .left, release: { buttons.append($0) }))
        #expect(buttons == [.left])
        #expect(!WindowsInputDriver.finishCancelledDrag(button: .middle, release: { button in
            buttons.append(button)
            throw UnexpectedDispatch.input
        }))
        #expect(buttons == [.left, .middle])
    }
}
