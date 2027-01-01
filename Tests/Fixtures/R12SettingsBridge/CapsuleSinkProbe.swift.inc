import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime

/// This fixture only supplies observation sinks. The runner inserts actual
/// SessionCoordinator resolver/presentation methods, using their Windows
/// branches; it is not a full app or Win32 simulation.
private actor Signal {
    var open = false
    var waiters: [CheckedContinuation<Void,Never>] = []
    func wait() async { if open { return }; await withCheckedContinuation { waiters.append($0) } }
    func signal() { open = true; let all=waiters;waiters.removeAll();for w in all {w.resume()} }
}
private final class LocaleBox: @unchecked Sendable {
    let lock=NSLock()
    var acknowledged: InterfaceLanguage = .english
    var staged: InterfaceLanguage = .english
    func stage(_ l: InterfaceLanguage) { lock.withLock{staged=l} }
    func accept() { lock.withLock{acknowledged=staged} }
    func current() -> InterfaceLanguage { lock.withLock{acknowledged} }
}
private struct FakeDeps { var currentDisplayLanguage: (@Sendable ()->InterfaceLanguage)? }
private enum SinkStage { case inputToReplySubmission }
private struct FakeClock { var keepNoticeOrAnswer = false }
private actor CaptionSink {
    let dependencies: FakeDeps
    let started: Signal
    var drawing: Task<Void,Never>?
    var activeTurnClock: FakeClock? = FakeClock()
    var generation: UInt64 = 10
    var spoken: [String] = []
    var visible: [String] = []
    var statuses: [AgentState] = []
    init(_ locale: LocaleBox, _ started:Signal, _ gate: Signal) {
        dependencies=FakeDeps(currentDisplayLanguage:{locale.current()})
        self.started=started;drawing=Task{await gate.wait()}
    }
    func canContinueGeneration(_ g:UInt64)->Bool { !Task.isCancelled && generation == g }
    func noteObjectiveIncomplete(generation:UInt64) {}
    func markLatency(_ stage:SinkStage,generation:UInt64) {}
    func speakReply(_ s:String,generation:UInt64) async {spoken.append(s)}
    func presentScopedState(_ state:AgentState,detail:String,generation:UInt64) async {statuses.append(state);visible.append(detail)}
    func retire() {generation += 1}
    func emit(_ kind:Int) async {
        await started.signal()
        switch kind {
        case 0: await presentFailure("unchanged spoken text",generation:10,interfaceNotice:RuntimeInterfaceNotice.failedFollowingWrite)
        case 1: await presentNotice("unchanged undo speech",generation:10,interfaceNotice:.unverifiedUndoRedo)
        case 2: await presentFailure("opaque custom failure",generation:10)
        default: await presentFailure("legacy audible phrase",generation:10,interfaceNotice:RuntimeHeardRequestNotice(heard:"fixture"))
        }
    }
// GENERATED_METHODS
}
@Suite("R12 actual Windows capsule policy with observed synthetic sinks")
private struct CapsuleSinkTests {
    @Test(arguments: [0,1,2,3])
    func acceptedVsStagedWhileWaiting(kind:Int) async {
        for accept in [false,true] {
            let locale=LocaleBox(), started=Signal(), gate=Signal()
            let sink=CaptionSink(locale,started,gate)
            let task=Task {await sink.emit(kind)}
            await started.wait();locale.stage(.japanese)
            if accept { locale.accept() }
            await gate.signal();await task.value
            let expectedLanguage:InterfaceLanguage=accept ? .japanese : .english
            let expected:String
            switch kind {
            case 0:expected=RuntimeInterfaceNotice.failedFollowingWrite.text(for:expectedLanguage)
            case 1:expected=RuntimeInterfaceNotice.unverifiedUndoRedo.text(for:expectedLanguage)
            case 2:expected="opaque custom failure"
            default:expected=RuntimeHeardRequestNotice(heard:"fixture").text(for:expectedLanguage)
            }
            let visible = await sink.visible, statuses = await sink.statuses, spoken = await sink.spoken
            #expect(visible == [expected])
            #expect(statuses == [kind==1 ? .interrupted:.error])
            #expect(spoken == [["unchanged spoken text","unchanged undo speech","opaque custom failure","legacy audible phrase"][kind]])
        }
    }
    @Test(arguments: [0,1,2,3])
    func staleGenerationNeverPublishesEvenAfterALocaleAck(kind:Int) async {
        let locale=LocaleBox(), started=Signal(), gate=Signal()
        let sink=CaptionSink(locale,started,gate)
        let task=Task {await sink.emit(kind)}
        await started.wait();await sink.retire();locale.stage(.chinese);locale.accept()
        await gate.signal();await task.value
        let visible = await sink.visible, spoken = await sink.spoken
        #expect(visible.isEmpty && spoken.isEmpty)
    }
}
