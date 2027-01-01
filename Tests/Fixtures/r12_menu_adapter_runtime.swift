import Foundation
import CWinUIA

/// Each controlled native wait is bounded even if an assertion fails.
final class Latch: @unchecked Sendable {
    private let arrived = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var count = 0
    var sends: Int { lock.withLock { count } }
    func park() {
        arrived.signal()
        precondition(resume.wait(timeout: .now()+3) == .success, "stuck test worker")
    }
    func waitForPark() async -> Bool { await Task.detached { self.arrived.wait(timeout: .now()+2) == .success }.value }
    func release() { resume.signal() }
    func sent() { lock.withLock { count += 1 } }
    func finish() { ended.signal() }
    func join() async -> Bool { await Task.detached { self.ended.wait(timeout: .now()+2) == .success }.value }
}
/// Fire the actual lane timer deterministically while a native worker is
/// parked. No sleep/poll, wall-clock expiry or live COM in this assertion.
final class DeadlineControl: @unchecked Sendable {
    private let lock = NSLock()
    private var callback: WindowsSnapshotReadLane.Job?
    private var expired = false
    func runtime() -> WindowsSnapshotReadLane.Runtime {
        .init(now: { self.lock.withLock { DispatchTime(uptimeNanoseconds: self.expired ? 10_000_000_000 : 1) } },
              arm: { _, action in self.lock.withLock { self.callback = action } },
              enqueue: { job in DispatchQueue.global().async(execute: job) })
    }
    func fire() {
        let callback = lock.withLock {
            self.expired = true
            defer { self.callback = nil }
            return self.callback
        }
        precondition(callback != nil); callback?()
    }
}
@main struct RunAdapter {
    static func main() async throws {
        let w = WindowCaptureIdentity(pid: 42, token: 71)
        let menu = ScreenElement(id: .init(rawValue: "menu"), role: .menuItem, rawRole: "AXMenuItem", subrole: nil,
                title: "Menu", label: nil, help: nil, placeholder: nil, frame: .init(minX: 10, minY: 10, maxX: 30, maxY: 30,
                size: .init(width: 20, height: 20)), app: .init(pid: 42, bundleID: "test.fixture", name: "Fixture"),
                actions: ["AXExpand","AXCollapse","AXPress"], isEnabled: true, parent:.init(rawValue:"bar"))
        var draftChild = ScreenElement(id: .init(rawValue: "child"), role: .menuItem, rawRole:"AXMenuItem", subrole:nil,
            title: "Enter Full Screen", label:nil, help:nil, placeholder:nil, frame:menu.frame,app:menu.app,actions:["AXPress"],isEnabled:true,parent:menu.id)
        let caseItem = draftChild; draftChild.parent = .init(rawValue:"replaced-parent")
        let differentParent = draftChild
        let evidence = ActionWindowEvidence(identity: w, rootElement: ElementID(rawValue: "window"))
        let reader = Bridge()
        var checks=0
        func expect(_ success: Bool, _ why: String) { precondition(success, why); checks+=1 }
        menu_fixture_reset(0,0)
        let external = WindowsMenuCommand(reader: reader, isActive: { preconditionFailure("unexpected admission") })
        let blockedEvenWhenInherited = await ActionWindowContext.$current.withValue(evidence) {
            await external.pressMenuItem(titledAnyOf:["Read"], in:menu.app!, timeout:.milliseconds(300))
        }
        expect(blockedEvenWhenInherited == .blockedBeforeCommand && menu_fixture_reads()==0 && menu_fixture_sends()==0,
               "a coincidentally inherited window cannot authorize an unknown command")
        let absent = await reader.setMenuExpansion(true, of: menu, within:w, requiring:nil)
        expect(absent == .notSent && menu_fixture_reads()==0 && menu_fixture_sends()==0,"no existing execution scope")
        do {
            let unexpected = try await reader.withMenuLookupAdmission(pid:42, until:.now + .seconds(1),active:{true}) { _ in true }
            expect(!unexpected,"An unscoped router cannot start lookup")
        } catch { checks += 1 }
        for goal in [false,true] {
            for mode: Int32 in 0...7 {
                menu_fixture_reset(goal ? 0 : 1, mode)
                let result = await ActionWindowContext.$current.withValue(evidence) {
                    await reader.setMenuExpansion(goal, of:menu, within:w, requiring:nil)
                }
                let requested = BoundMenuExpansionState(expanded:goal,generation:11,rootGeneration:7)
                let expected: BoundMenuExpansionOutcome
                switch mode {
                case 0: expected = .changed(requested)
                case 2,4: expected = .notSent
                default: expected = .unconfirmed
                }
                expect(result==expected,"C/Swift classification \(goal)/\(mode)")
                expect(menu_fixture_sends()==([2,4,7].contains(mode) ? 0 : 1),"ABI single dispatch \(mode)")
            }
            menu_fixture_reset(goal ? 1:0,0)
            let satisfied = await ActionWindowContext.$current.withValue(evidence) {
                await reader.setMenuExpansion(goal, of:menu, within:w, requiring:nil)
            }
            expect(satisfied == .already(.init(expanded:goal,generation:11,rootGeneration:7))
                && menu_fixture_reads()==2 && menu_fixture_sends()==0,"two scoped reads; no-op")
        }
        func makePurpose() -> LocalVisibleMenuPurpose { LocalVisibleMenuPurpose(stepID:UUID(),goal:.enterFullScreen,
             target:LocalVisibleMenuPurpose.Subject(caseItem)!,topMenu:LocalVisibleMenuPurpose.Subject(menu)!,
             root:evidence.rootElement!,window:w,generation:77)! }
        let unopened = makePurpose()
        let noScope = await reader.invokeVisibleFullscreenMenu(caseItem,purpose:unopened)
        expect(noScope == .notSent, "Visible item alone grants nothing")
        let noApproval = await ActionWindowContext.$current.withValue(evidence) {
            await reader.invokeVisibleFullscreenMenu(caseItem,purpose:unopened)
        }
        expect(noApproval == .notSent, "Matching metadata without the executor does not create authority")
        for mode: Int32 in [0,8,9,10] {
            let purpose=makePurpose()
            expect(purpose.beginExecutor(step:purpose.stepID),"Original executor can admit once")
            menu_fixture_reset(0,mode)
            let result = await ActionWindowContext.$current.withValue(evidence) {
                await reader.invokeVisibleFullscreenMenu(caseItem,purpose:purpose)
            }
            let expected: VisibleWindowMenuInvocation = mode == 0 ? .invocationAccepted : mode == 10 ? .possiblySent : .notSent
            expect(result == expected && menu_fixture_bindings()==1 && menu_fixture_sends()==([0,10].contains(mode) ? 1:0)
                   && menu_fixture_reads()==0, "One visible child, never expand or search; no window-mode claim")
            let calls = menu_fixture_sends(), bindings = menu_fixture_bindings()
            let replay = await ActionWindowContext.$current.withValue(evidence) {
                await reader.invokeVisibleFullscreenMenu(caseItem,purpose:purpose)
            }
            expect(replay == .notSent && menu_fixture_sends() == calls && menu_fixture_bindings() == bindings,
                   "A copy or replay cannot enter the adapter again, even after a pre-dispatch refusal")
        }
        menu_fixture_reset(0,0)
        let purpose = makePurpose()
        expect(purpose.beginExecutor(step:purpose.stepID),"original scoped attempt")
        let staleParent = await ActionWindowContext.$current.withValue(evidence) {
            await reader.invokeVisibleFullscreenMenu(differentParent,purpose:purpose)
        }
        expect(staleParent == .notSent && menu_fixture_bindings()==0 && menu_fixture_sends()==0,"No authority for replaced parent")
        let child = caseItem
        let noLookup = await ActionWindowContext.$current.withValue(evidence) {
            await reader.boundMenuChild(child, of:menu, within:w)
        }
        expect(noLookup==nil,"no child permission without a complete lookup scope")
        menu_fixture_reset(0,0)
        let childResult = try await ActionWindowContext.$current.withValue(evidence) {
            try await reader.withMenuLookupAdmission(pid:42, until:.now + .seconds(1),active:{true}) { _ in
                guard let binding = await reader.boundMenuChild(child, of:menu, within:w) else { return false }
                let denied = await reader.pressBoundMenuChild(child, of:menu, within:w,bound:.init(item:9,parent:11,root:7))
                let accepted = await reader.pressBoundMenuChild(child, of:menu, within:w,bound:binding)
                return denied == .refused && accepted == .done
            }
        }
        expect(childResult && menu_fixture_sends()==1,"only the exact retained item can enter native invoke")
        for timeout in [false, true] { for afterCommit in [false,true] {
            let gate = Latch(), clock = DeadlineControl()
            let delayed = Bridge(lane: WindowsSnapshotReadLane(runtime: clock.runtime()))
            let pending = Task { await ActionWindowContext.$current.withValue(evidence) {
                await delayed.probeDeferred(menu:menu, window:w, gate:gate, after:afterCommit, until:.now + .seconds(2))
            }}
            let parked = await gate.waitForPark()
            expect(parked,"genuinely blocked synthetic native worker")
            if timeout { clock.fire() } else { pending.cancel() }
            let outcome = await pending.value
            expect(outcome == (afterCommit ? 3 : 4),"Stop/timeout before vs after final commit")
            let queued = await ActionWindowContext.$current.withValue(evidence) {
                await delayed.probeDeferred(menu:menu, window:w, gate:Latch(), after:false, until:.now + .seconds(2))
            }
            expect(queued == 4, "a stuck native worker must not be queued, replaced or replayed")
            gate.release()
            let done = await gate.join()
            expect(done && gate.sends==(afterCommit ? 1 : 0),"late result cannot commit or replay")
        }}
        print("R12 actual Swift admission/worker + fake C ABI: \(checks) assertions passed")
    }
}
