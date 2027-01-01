import Foundation
import Dispatch
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereWindows

@Suite("WindowsAccessibilityReader session boundary")
struct WindowsAccessibilityBoundaryTests {
    @Test("last UIA mutation check refuses a changed desktop/window or revoked request")
    func finalNativePermitIsLiveAndFailClosed() {
        var calls = 0
        #expect(!WindowsAccessibilityReader.finalMutationPermitted(stillAllowed: { false }) { calls += 1 })
        #expect(calls == 0)
        for refusal in [InputDispatchRefusal.hostUnavailable, .windowChanged] {
            #expect(!WindowsAccessibilityReader.finalMutationPermitted(stillAllowed: { true }) { throw refusal })
        }
        var allowed = true
        #expect(!WindowsAccessibilityReader.finalMutationPermitted(stillAllowed: { allowed }) { allowed = false })
        #expect(WindowsAccessibilityReader.finalMutationPermitted(stillAllowed: { true }) { calls += 1 })
        #expect(calls == 1)
    }

    @Test("only an explicit unsupported selection permits another input route")
    func selectionRequiresExplicitUnsupportedResult() throws {
        let id = ElementID(rawValue: "synthetic-selection")
        try WindowsAccessibilityReader.checkSelectionResult(0, on: id)
        for status: Int32 in [1, 2] {
            #expect(throws: AccessibilityActionError.notSent(id, action: "AXSelect")) {
                try WindowsAccessibilityReader.checkSelectionResult(status, on: id)
            }
        }
        for status: Int32 in [3, -1, 99] {
            #expect(throws: AccessibilityActionError.unconfirmed(id, action: "AXSelect")) {
                try WindowsAccessibilityReader.checkSelectionResult(status, on: id)
            }
        }
        #expect(throws: CancellationError.self) { try WindowsAccessibilityReader.checkSelectionResult(4, on: id) }
        #expect(throws: LumiereError.unsupported("This element cannot be selected")) {
            try WindowsAccessibilityReader.checkSelectionResult(5, on: id)
        }
    }

    @Test("Typed target identity does not accept recycled IDs, roles, labels or geometry")
    func typedMutationUsesActualDecodedIDAndExistingIdentity() throws {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 7)
        let id = ElementID(rawValue: "runtime")
        let approved = ScreenElement(id: id, role: .checkbox, rawRole: "AXCheckBox", title: "Option",
            value: "0", frame: Rect(x: 10, y: 10, width: 80, height: 25), app: app)
        var live = approved
        live.value = "1" // State is checked by the separate native receipt.
        try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: "recycled", live: live)
        }
        live.title = "Other"
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
        }
        live = approved; live.role = .radio
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
        }
        live = approved; live.frame = Rect(x: 200, y: 200, width: 80, height: 25)
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
        }
        live = approved; live.id = ElementID(rawValue: "replacement")
        #expect(throws: InputDispatchRefusal.windowChanged) {
            try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
        }
    }

    @Test("Typed target uses content as identity for unnamed cells, not mutable control state")
    func typedMutationPreservesUnnamedContentIdentity() throws {
        let id = ElementID(rawValue: "synthetic-item")
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 7)
        for role in [ElementRole.staticText, .link, .cell, .menuItem] {
            var approved = ScreenElement(id: id, role: role, rawRole: role.rawValue,
                value: "A", frame: Rect(x: 10, y: 10, width: 80, height: 25), app: app)
            try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: approved)
            var live = approved; live.value = "B"
            #expect(throws: InputDispatchRefusal.windowChanged) {
                try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
            }
            live.value = nil
            #expect(throws: InputDispatchRefusal.windowChanged) {
                try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
            }
            approved.title = "Named item"; live = approved; live.value = "changed"
            try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
        }
        for role in [ElementRole.checkbox, .radio, .tab, .row, .textField, .textArea, .slider] {
            let approved = ScreenElement(id: id, role: role, rawRole: role.rawValue, value: "old state",
                frame: Rect(x: 10, y: 10, width: 80, height: 25), app: app)
            var live = approved; live.value = "new state"; live.isSelected.toggle()
            try WindowsAccessibilityReader.verifyTypedMutationIdentity(approved: approved, nativeID: id.rawValue, live: live)
        }
    }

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

    // Runtime IDs from a real Windows UIA tree are not a deterministic
    // fixture: a miss may scan the desktop and legitimately exceed 2 s.
    // These tests still call reader.pin, but supply a controlled provider
    // and monotonic deadline. No COM/screen observation is involved.
    private final class PinProvider: @unchecked Sendable {
        typealias Job = WindowsSnapshotReadLane.Job
        private let lock = NSLock()
        private let initialTime = DispatchTime(uptimeNanoseconds: 1_000)
        private var elapsed = false
        private var alarm: (DispatchTime, Job)?
        private var lookups: [String] = []
        private let blockFirst: Bool
        private let answer: String?
        private let gate = DispatchSemaphore(value: 0)
        let started = AsyncStream<String>.makeStream()
        let returned = AsyncStream<Void>.makeStream()

        init(blockFirst: Bool = false, answer: String? = nil) {
            self.blockFirst = blockFirst
            self.answer = answer
        }
        var ids: [String] { lock.withLock { lookups } }

        func reader() -> WindowsAccessibilityReader {
            let lane = WindowsSnapshotReadLane(runtime: .init(
                now: { [self] in lock.withLock { elapsed ? initialTime + .seconds(2) : initialTime } },
                arm: { [self] target, fire in lock.withLock { alarm = (target, fire) } },
                enqueue: { [self] job in
                    Thread.detachNewThread { [self] in
                        job()
                        returned.continuation.yield(())
                    }
                }))
            return WindowsAccessibilityReader(includeConsoleHostsAsOwn: false,
                                               pinReadLane: lane, lookupPinnedElement: { [self] in lookup($0) })
        }

        func lookup(_ id: String) -> String? {
            let shouldBlock = lock.withLock {
                lookups.append(id)
                return blockFirst && lookups.count == 1
            }
            started.continuation.yield(id)
            if shouldBlock { gate.wait() }
            return answer
        }

        func expire() throws {
            let fire: Job? = lock.withLock {
                guard let (deadline, action) = alarm, deadline == initialTime + .seconds(2) else { return nil }
                elapsed = true
                alarm = nil
                return action
            }
            let action = try #require(fire)
            action()
        }
        func release() { gate.signal() }
    }

    private var syntheticApproval: ScreenElement {
        ScreenElement(id: ElementID(rawValue: "999999,888888,777777"),
                      role: .button, rawRole: "button")
    }

    @Test("pin on a vanished runtime id throws ApprovedElementError.vanished", .timeLimit(.minutes(1)))
    func pinVanished() async {
        let provider = PinProvider(), reader = provider.reader()
        let element = syntheticApproval
        await #expect(throws: ApprovedElementError.vanished(element.id)) { _ = try await reader.pin(element) }
        #expect(provider.ids == [element.id.rawValue])
    }

    @Test("an invalid pin response is an observation failure, not a vanished element", .timeLimit(.minutes(1)))
    func invalidPinResponse() async {
        let provider = PinProvider(answer: "{"), reader = provider.reader()
        let element = syntheticApproval
        await #expect(throws: LumiereError.system(operation: "uia.pin", code: 0)) { _ = try await reader.pin(element) }
        #expect(provider.ids == [element.id.rawValue])
    }

    @Test("a pin deadline is not a vanished element and cannot admit a second worker", .timeLimit(.minutes(1)))
    func pinDeadlineIsNotVanished() async throws {
        let provider = PinProvider(blockFirst: true), reader = provider.reader()
        let element = syntheticApproval
        let pending = Task { try await reader.pin(element) }
        defer { provider.release(); pending.cancel() }
        var starts = provider.started.stream.makeAsyncIterator()
        let id = await starts.next()
        try #require(id == element.id.rawValue)
        try provider.expire() // asserts the production budget is still exactly 2 s
        await #expect(throws: WindowsSnapshotReadLane.Failure.deadline) { _ = try await pending.value }
        await #expect(throws: WindowsSnapshotReadLane.Failure.occupied) { _ = try await reader.pin(element) }
        #expect(provider.ids == [element.id.rawValue])
        provider.release() // the provider now reports nil, after the deadline
        var completions = provider.returned.stream.makeAsyncIterator()
        let completed: Void? = await completions.next()
        try #require(completed != nil)
        // The expired lookup returned no result, even though its actual
        // native work finished. Only a fresh lookup can now report absence.
        await #expect(throws: ApprovedElementError.vanished(element.id)) { _ = try await reader.pin(element) }
        #expect(provider.ids == [element.id.rawValue, element.id.rawValue])
        await #expect(throws: WindowsSnapshotReadLane.Failure.deadline) { _ = try await pending.value }
    }
}
