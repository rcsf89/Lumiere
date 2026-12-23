import Foundation
import Testing
import VersaillesRuntime
@testable import VersaillesWindows

@Suite("Desktop training requires no real resources and never interrupts a live request")
struct WindowsTrainingAdmissionTests {
    private final class FactoryCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func create() -> Int { lock.withLock { value += 1; return value } }
        var count: Int { lock.withLock { value } }
    }

    @Test("First training opens with the real-resource factory untouched")
    func firstOpeningIsSynthetic() async throws {
        let counter = FactoryCounter()
        let slot = WindowsLazySessionSlot<Int>(factory: { counter.create() })
        let gate = WindowsTrainingAdmission()

        let check = gate.beginTrainingCheck()
        guard case let .check(id) = check else {
            Issue.record("Training was not admitted on a fresh shell")
            return
        }
        let current = await slot.existing()
        #expect(current == nil)
        #expect(counter.count == 0)
        var printed: String?
        gate.finishTrainingCheck(id, sessionIdle: current == nil) { decision in
            printed = decision == .preview ? WindowsTrainingPresentation.exampleText() : WindowsTrainingPresentation.busy
        }
        #expect(printed?.contains("SIMULAÇÃO") == true)
        #expect(printed?.contains("Ações executadas: 0") == true)
        #expect(counter.count == 0)
        #expect(await slot.existing() == nil)
        // Proof of the seam: only an explicit real access uses the factory, once.
        #expect(await slot.obtainForRealWork() == 1)
        #expect(await slot.obtainForRealWork() == 1)
        #expect(counter.count == 1)
    }

    @Test("A queued real operation is already busy before its Task runs")
    func activeWorkIsNeverInterrupted() throws {
        let gate = WindowsTrainingAdmission()
        let real = try #require(gate.beginReal(.task))
        #expect(gate.beginTrainingCheck() == .busy)
        gate.finishReal(real)
        let check = gate.beginTrainingCheck()
        guard case let .check(id) = check else {
            Issue.record("Completed work still holds its reservation")
            return
        }
        var decision: WindowsTrainingAdmission.Presentation?
        // The coordinator independently reports an ongoing real task.
        gate.finishTrainingCheck(id, sessionIdle: false) { decision = $0 }
        #expect(decision == .busy)
    }

    @Test("A new real task invalidates a delayed training presentation")
    func delayedTrainingCannotCoverRealWork() throws {
        let gate = WindowsTrainingAdmission()
        guard case let .check(id) = gate.beginTrainingCheck() else { return }
        #expect(gate.beginTrainingCheck() == .alreadyPending)
        let real = try #require(gate.beginReal(.settings))
        var calls = 0
        gate.finishTrainingCheck(id, sessionIdle: true) { _ in calls += 1 }
        #expect(calls == 0)
        #expect(gate.beginTrainingCheck() == .busy)
        gate.finishReal(real)
        guard case let .check(next) = gate.beginTrainingCheck() else {
            Issue.record("Expected a new training reservation")
            return
        }
        #expect(id != next)
        gate.finishTrainingCheck(id, sessionIdle: true) { _ in calls += 1 }
        #expect(calls == 0)
        gate.finishTrainingCheck(next, sessionIdle: true) { result in
            #expect(result == .preview)
            calls += 1
        }
        #expect(calls == 1)
    }

    @Test("Voice remains reserved until explicit stop; an older stop cannot release newer voice")
    func voiceReservation() throws {
        let gate = WindowsTrainingAdmission()
        let first = try #require(gate.beginReal(.voice))
        gate.finishReal(first)
        #expect(gate.beginTrainingCheck() == .busy)
        let earlyStop = try #require(gate.beginReal(.stop))
        let newer = try #require(gate.beginReal(.voice))
        gate.finishReal(earlyStop, voiceStopped: true)
        gate.finishReal(newer)
        #expect(gate.beginTrainingCheck() == .busy)
        let incomplete = try #require(gate.beginReal(.stop))
        gate.finishReal(incomplete, voiceStopped: false)
        #expect(gate.beginTrainingCheck() == .busy)
        let stopped = try #require(gate.beginReal(.stop))
        gate.finishReal(stopped, voiceStopped: true)
        guard case .check = gate.beginTrainingCheck() else {
            Issue.record("A completed explicit stop should release admission")
            return
        }
    }

    @Test("Closing the shell rejects late presentations and does not create resources")
    func shutdownDoesNotCreateSession() async {
        let counter = FactoryCounter()
        let slot = WindowsLazySessionSlot<Int>(factory: { counter.create() })
        let gate = WindowsTrainingAdmission()
        guard case let .check(id) = gate.beginTrainingCheck() else { return }
        gate.close()
        #expect(await slot.close() == nil)
        #expect(gate.beginTrainingCheck() == .closed)
        #expect(gate.beginReal(.task) == nil)
        var presented = false
        gate.finishTrainingCheck(id, sessionIdle: true) { _ in presented = true }
        #expect(!presented)
        #expect(await slot.obtainForRealWork() == nil)
        #expect(counter.count == 0)
    }
    @Test("The native callback carries only a canonical correlation nonce")
    func requestIdentifierIsNotText() {
        #expect(WindowsTrainingPresentation.requestID("1") == 1)
        #expect(WindowsTrainingPresentation.requestID("18446744073709551615") == UInt64.max)
        for payload in ["", "0", "01", "+1", " 1", "1 ", "18446744073709551616", "run this now"] {
            #expect(WindowsTrainingPresentation.requestID(payload) == nil)
        }
    }

    @Test("The native selector carries only a nonce and an allowlisted scenario")
    func scenarioTransport() {
        for scenario in TrainingScenario.allCases {
            let payload = "19:" + scenario.rawValue
            let request = WindowsTrainingPresentation.request(payload)
            #expect(request?.id == 19)
            #expect(request?.scenario == scenario)
            let preview = WindowsTrainingPresentation.exampleText(scenario: scenario)
            #expect(preview.contains(scenario.title))
            #expect(preview.contains("Ações executadas: 0"))
        }
        for payload in ["1", "0:text", "01:text", "1:Text", "1:secret prompt", "1:https://example.invalid/",
                        "1:text:sensitive", "1:", ":text", "18446744073709551616:text",
                        "1:C:\\path\\plan.txt"] {
            #expect(WindowsTrainingPresentation.request(payload) == nil)
        }
    }

}
