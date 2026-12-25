import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereWindows

@Suite("WindowsAccessibilityReader session boundary")
struct WindowsAccessibilityBoundaryTests {
    @Test("revoked session refuses every mutation before touching the desktop")
    func revokedReader() async {
        let reader = WindowsAccessibilityReader(includeConsoleHostsAsOwn: false, mutationAllowed: { false })
        let id = ElementID(rawValue: "999999,888888,777777")
        await #expect(throws: CancellationError.self) { try await reader.perform("AXPress", on: id) }
        await #expect(throws: CancellationError.self) { try await reader.setValue("example", on: id) }
        await #expect(throws: CancellationError.self) { try await reader.select(id) }
        await #expect(throws: CancellationError.self) { try await reader.focus(id) }
    }
}

@Suite("WindowsAccessibilityReader own-process detection")
struct WindowsAccessibilityOwnProcessTests {
    @Test("console-hosted reader includes the current pid among own processes")
    func consoleHosted() {
        let reader = WindowsAccessibilityReader(includeConsoleHostsAsOwn: true)
        #expect(reader.ownProcessIDs.contains(ProcessInfo.processInfo.processIdentifier))
    }

    @Test("desktop reader treats only the current pid as its own UI")
    func desktopOnly() {
        let reader = WindowsAccessibilityReader(includeConsoleHostsAsOwn: false)
        #expect(reader.ownProcessIDs == [ProcessInfo.processInfo.processIdentifier])
    }
}

@Suite("WindowsAccessibilityReader streams and pinning")
struct WindowsAccessibilityStreamTests {
    @Test("changes(for:) on an own-process app finishes immediately", .timeLimit(.minutes(1)))
    func ownAppChangesFinish() async {
        let reader = WindowsAccessibilityReader(includeConsoleHostsAsOwn: false)
        let app = AppRef(bundleID: nil, name: "self", pid: ProcessInfo.processInfo.processIdentifier)
        var received = 0
        for await _ in reader.changes(for: app) {
            received += 1
        }
        #expect(received == 0)
    }

    @Test("pin on a vanished runtime id throws ApprovedElementError.vanished")
    func pinVanished() async {
        let reader = WindowsAccessibilityReader()
        let element = ScreenElement(
            id: ElementID(rawValue: "999999,888888,777777"),
            role: .button,
            rawRole: "button"
        )
        do {
            _ = try await reader.pin(element)
            Issue.record("expected ApprovedElementError.vanished")
        } catch let error as ApprovedElementError {
            guard case .vanished(let id) = error else {
                Issue.record("expected .vanished, got \(error)")
                return
            }
            #expect(id == element.id)
        } catch {
            Issue.record("expected ApprovedElementError, got \(error)")
        }
    }
}
