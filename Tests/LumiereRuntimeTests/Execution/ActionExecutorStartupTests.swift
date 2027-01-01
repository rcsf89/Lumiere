import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("Native action cannot outrun interrupt startup")
struct ActionExecutorStartupTests {
    private struct Fixture {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 11)
        let field: ScreenElement
        let input = FakeInputDriver()
        let bus = EventBus()
        let page: AccessibilitySnapshot
        let action: Action
        let window: WindowCaptureIdentity
        init() throws {
            field = ScreenElement(id: ElementID(rawValue: "field"), role: .textField, rawRole: "AXTextField",
                title: "Test field", value: "", frame: Rect(x: 10, y: 10, width: 100, height: 25),
                isEnabled: true, isFocused: true, app: app)
            page = AccessibilitySnapshot(app: app, windowTitle: "Fixture", elements: [field], capturedAt: .now, focusedElement: field.id)
            action = .press(try KeyCombo(key: "w", modifiers: [.command]))
            window = WindowCaptureIdentity(pid: app.pid, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        }

        func executor() -> ActionExecutor {
            let reader = FakeAccessibilityReader(snapshots: [page], frontmost: app)
            return ActionExecutor(input: input, applications: FakeApplicationController(runningApplications: [app]),
                accessibility: reader, eventBus: bus, clock: RecordingClock(),
                style: { ActionStyle(typingMode: .fastTyping, visibility: .foreground) })
        }

        func run(_ executor: ActionExecutor) async -> ActionExecutionResult {
            await ActionWindowContext.$current.withValue(ActionWindowEvidence(identity: window, rootElement: nil)) {
                await executor.executeStep(ActionStep(id: UUID(), action: action, origin: .planner),
                    approvedTarget: field, approvedDropTarget: nil, approvedApplication: app)
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func stopWhileWorkerAwaitsInterruptRegistrationNeverDispatches() async throws {
        let fixture = try Fixture(), parked = LoopLatch()
        var configured = fixture.executor()
        configured.startupCheckpoint = { phase in
            if case .beforeInterruptRegistration = phase { await parked.enterAndWait() }
        }
        let executor = configured
        let work = Task { await fixture.run(executor) }
        #expect(await parked.waitUntilEntered())
        #expect(await executor.interruptionSnapshot().activeStepCount == 0)
        #expect(fixture.input.recordedPrimitives().isEmpty)
        work.cancel()
        await parked.open()
        let result = await work.value
        #expect(result.outcome == .cancelled && result.journalEffect == false)
        #expect(fixture.input.recordedPrimitives().isEmpty)
        #expect(await executor.interruptionSnapshot().activeStepCount == 0)
        executor.stopMonitoring()
    }

    @Test(.timeLimit(.minutes(1)), arguments: [UserInputEvent.mouseClicked, .keyPressed])
    func registeredPhysicalInterruptBeforeDispatchCancelsParkedWorker(_ event: UserInputEvent) async throws {
        let fixture = try Fixture(), parked = LoopLatch()
        var configured = fixture.executor()
        configured.startupCheckpoint = { phase in
            if case .beforeDispatch = phase { await parked.enterAndWait() }
        }
        let executor = configured
        let collector = await EventCollector(bus: fixture.bus)
        let work = Task { await fixture.run(executor) }
        #expect(await parked.waitUntilEntered())
        #expect(await executor.interruptionSnapshot().activeStepCount == 1)
        #expect(fixture.input.recordedPrimitives().isEmpty)
        fixture.input.simulateUserActivity(event)
        let expected: InterruptSource = event == .mouseClicked ? .userMouse : .userKeyboard
        #expect(await waitUntil {
            await collector.events.contains { if case let .interrupted(source) = $0 { return source == expected }; return false }
        })
        await parked.open()
        let result = await work.value
        #expect(result.outcome == .cancelled && result.interruptSource == expected && result.journalEffect == false)
        #expect(fixture.input.recordedPrimitives().isEmpty)
        #expect(await executor.interruptionSnapshot().activeStepCount == 0)
        executor.stopMonitoring()
        await collector.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func retiringMonitorBeforeRegistrationCannotBorrowSuccessor() async throws {
        let fixture = try Fixture(), parked = LoopLatch()
        var configured = fixture.executor()
        configured.startupCheckpoint = { phase in
            if case .beforeInterruptRegistration = phase { await parked.enterAndWait() }
        }
        let oldExecutor = configured
        let old = Task { await fixture.run(oldExecutor) }
        #expect(await parked.waitUntilEntered())
        #expect(fixture.input.recordedPrimitives().isEmpty)
        oldExecutor.stopMonitoring()
        // The copy shares InterruptSession and now starts a new monitor.
        var successor = oldExecutor
        successor.startupCheckpoint = nil
        let freshResult = await fixture.run(successor)
        #expect(freshResult.outcome == .success)
        #expect(fixture.input.recordedPrimitives().count == 1)
        await parked.open()
        let oldResult = await old.value
        #expect(oldResult.outcome == .cancelled && oldResult.journalEffect == false)
        #expect(fixture.input.recordedPrimitives().count == 1)
        successor.stopMonitoring()
    }

    @Test(.timeLimit(.minutes(1)))
    func retiringReadyMonitorBetweenRegistrationAndDispatchAlsoRefuses() async throws {
        let fixture = try Fixture(), parked = LoopLatch()
        var configured = fixture.executor()
        configured.startupCheckpoint = { phase in
            if case .beforeDispatch = phase { await parked.enterAndWait() }
        }
        let oldExecutor = configured
        let old = Task { await fixture.run(oldExecutor) }
        #expect(await parked.waitUntilEntered())
        oldExecutor.stopMonitoring()
        await parked.open()
        let result = await old.value
        #expect(result.outcome == .cancelled && result.journalEffect == false)
        #expect(fixture.input.recordedPrimitives().isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func normalRegisteredWorkerDispatchesExactlyOnce() async throws {
        let fixture = try Fixture(), parked = LoopLatch()
        var configured = fixture.executor()
        configured.startupCheckpoint = { phase in
            if case .beforeInterruptRegistration = phase { await parked.enterAndWait() }
        }
        let executor = configured
        let task = Task { await fixture.run(executor) }
        #expect(await parked.waitUntilEntered())
        #expect(fixture.input.recordedPrimitives().isEmpty)
        await parked.open()
        let result = await task.value
        #expect(result.outcome == .success && result.journalEffect == true)
        #expect(fixture.input.recordedPrimitives().count == 1)
        executor.stopMonitoring()
    }
}
