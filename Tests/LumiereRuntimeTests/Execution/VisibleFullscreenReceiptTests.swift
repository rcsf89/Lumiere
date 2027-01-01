import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

@Suite("A visible menu Invoke is not a verified fullscreen transition")
struct VisibleFullscreenReceiptTests {
    private static let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 28)
    private static let other = AppRef(bundleID: "test.other", name: "Other", pid: 29)
    private static let w = WindowCaptureIdentity(pid: app.pid, token: 724,
        frame: Rect(x: 0, y: 0, width: 640, height: 480))
    private enum Mode: CaseIterable, Sendable {
        case accepted, uncertain, denied, noScope, wrongRoot, wrongWindow, wrongGeneration, wrongOrigin
        case wrongTarget, wrongAction, wrongStep, lostFocus, replacedParent, replacedTitle, noPressAction, wrongPurpose
    }
    private static func id(_ value: String) -> ElementID { ElementID(rawValue: value) }
    private static func page(enter: Bool, title override: String? = nil, intermediate: Bool = false) -> AccessibilitySnapshot {
        func item(_ key: String, _ role: ElementRole, _ rawRole: String, _ title: String, _ parent: String?, _ d: Int,
                  _ actions: [String] = []) -> ScreenElement {
            ScreenElement(id:id(key), role:role, rawRole:rawRole, title:title, frame: Rect(x:10,y:15,width:100,height:28),
                isEnabled:true, actions:actions, parent:parent.map(id), depth:d, app:app)
        }
        let target = item("target", .menuItem, "AXMenuItem", override ?? (enter ? "Enter Full Screen" : "Exit Full Screen"),
                          intermediate ? "container" : "menu", intermediate ? 4 : 3, ["AXPress"])
        let chain = [item("root", .window, "AXWindow", "Window", nil, 0),item("bar",.menuBar,"AXMenuBar","Menu bar","root",1),
                     item("menu",.menuItem,"AXMenuItem","View","bar",2,["AXExpand","AXCollapse"])]
            + (intermediate ? [item("container",.menu,"AXMenu","Options","menu",3)] : []) + [target]
        var s = AccessibilitySnapshot(app:app,elements:chain,capturedAt:.now)
        s.windowCaptureIdentity = w
        return s
    }
    private static func proof(_ snapshot: AccessibilitySnapshot, _ enter: Bool, stepID: UUID = UUID()) -> LocalVisibleMenuPurpose? {
        ScreenIntentResolver.visibleWindowMenuPurpose(enter:enter,itemID:id("target"),on:snapshot,generation:41,stepID:stepID)
    }
    @Test(arguments: [false, true], [false, true])
    func visibleTopologyAndGoalAreLocal(_ enter: Bool, _ intermediate: Bool) throws {
        let s = Self.page(enter:enter,intermediate:intermediate)
        let p = try #require(Self.proof(s,enter))
        #expect(p.goal == (enter ? .enterFullScreen : .exitFullScreen))
        #expect(p.root == Self.id("root") && p.target.id == Self.id("target") && p.topMenu.id == Self.id("menu"))
        #expect(p.window == Self.w && p.generation == 41)
        #expect(p.topMenu.nativeParent().value == nil && p.topMenu.nativeParent().actions.isEmpty)
        #expect(Self.proof(s,!enter) == nil)
        #expect(Self.proof(Self.page(enter:enter,title:enter ? "Enter Full Screen (f)" : "Exit Full Screen (f)"),enter) != nil)
        #expect(ScreenIntentResolver.visibleWindowMenuPurpose(enter:enter,itemID:Self.id("target"),on:s,generation:0,stepID:UUID()) == nil)
        var duplicate = s; duplicate.elements.append(s.elements[1])
        #expect(Self.proof(duplicate,enter) == nil)
        var truncated = s; truncated.truncated = true
        #expect(Self.proof(truncated,enter) == nil)
        var foreign = s; foreign.elements[1].app = Self.other
        #expect(Self.proof(foreign,enter) == nil)
        var hidden = s; hidden.elements.removeLast()
        #expect(Self.proof(hidden,enter) == nil)
        var wrong = s; wrong.elements[2].isEnabled = false
        #expect(Self.proof(wrong,enter) == nil)
    }

    private actor RecordingMenu: MenuCommandPressing {
        private(set) var calls=0
        func pressMenuItem(titledAnyOf titles:[String],in app:AppRef,timeout:Duration) async -> MenuCommandOutcome {
            calls += 1; return .notPressed
        }
    }

    /// The WinUI target resolution is intentionally only enabled by the Windows build.
    /// On other platforms the same synthetic snapshot must not turn it on.
    @Test(arguments:[false,true],[UInt64(0),UInt64(41)])
    func platformRouteCanOnlyMarkTheExistingWindowsTurn(_ enter:Bool,_ generation:UInt64) async throws {
        let s=Self.page(enter:enter), port=RecordingMenu()
        var router=TurnRouterEngine(); router.menuCommand=port
        let result=try await router.screenIntentDecision(.fullScreen(enter:enter),
            transcript:RoutingFixtures.transcript(enter ? "enter full screen" : "exit full screen"),
            snapshot:s,screenImage:nil,screenImageFrameInPoints:nil,
            context:RouterSessionContext(sessionOpen:true,snapshotGeneration:generation))
        #if os(Windows)
        #expect(await port.calls == 0)
        if generation == 0 {
            guard case .menuNotice(.blockedBeforeCommand,_) = result
            else { Issue.record("Missing provenance must not fall through to a generic press"); return }
            return
        }
        guard case let .steps(steps,_,kind) = result else { Issue.record("Expected an ordinary gated local step"); return }
        let step=try #require(steps.first), p=try #require(step.localVisibleMenuPurpose)
        #expect(kind == .local && steps.count == 1 && p.stepID == step.id)
        #expect(p.goal == (enter ? .enterFullScreen : .exitFullScreen))
        #expect(step.action == .performElementAction(Self.id("target"),name:"AXPress"))
        #expect(step.provenance?.snapshotGeneration == generation && step.origin == .fastPath)
        #else
        #expect(await port.calls == 1)
        guard case let .steps(steps,_,_) = result else { Issue.record("Expected existing non-Windows menu fallback"); return }
        #expect(!steps.isEmpty && steps.allSatisfy { $0.localVisibleMenuPurpose == nil })
        #endif
    }

    @Test(arguments: ["Enter Full Screen (purchase)", "Enter Full Screen (then delete)", "Exit Full Screen", "Full Screen", "Delete"])
    func aQualifierIsNotPermission(_ title: String) {
        #expect(Self.proof(Self.page(enter:true,title:title),true) == nil)
    }

    @Test func purposeAndWindowNeverSurviveAJSONRoundTrip() throws {
        let s = Self.page(enter:true), p = try #require(Self.proof(s,true))
        let action: Action = .performElementAction(Self.id("target"),name:"AXPress")
        let plain = ActionStep(id:p.stepID,action:action,origin:.fastPath,
            provenance:StepProvenance(referencedElementIDs:[Self.id("target")],snapshotGeneration:41))
        var local = plain; local.localVisibleMenuPurpose=p
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(local)
        #expect(try bytes == encoder.encode(plain))
        #expect(local.withoutLocalMenuPurpose == plain && local.localVisibleMenuPurpose != nil)
        #expect(!String(decoding: bytes, as: UTF8.self).contains("Full Screen"))
        let decoded = try JSONDecoder().decode(ActionStep.self,from:bytes)
        #expect(decoded == plain && decoded.localVisibleMenuPurpose == nil && local != plain)
        let keys = Set([plain,local])
        #expect(Set([decoded,plain]).count == 1 && keys.count == 2)
        let copied = try #require(local.localVisibleMenuPurpose)
        #expect(!copied.enterAdapter() && !copied.beginExecutor(step:UUID()))
        #expect(p.beginExecutor(step:plain.id) && !copied.beginExecutor(step:plain.id))
        #expect(copied.enterAdapter() && !p.enterAdapter() && !copied.beginExecutor(step:plain.id))
        #expect(keys.contains(local)) // consuming the replay brake cannot corrupt a dictionary/set
        var forged = try #require(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        forged["localVisibleMenuPurpose"] = ["goal":"enterFullScreen","window":724,"generation":41]
        let result = try JSONDecoder().decode(ActionStep.self,from:JSONSerialization.data(withJSONObject:forged))
        #expect(result == plain && result.localVisibleMenuPurpose == nil)
    }

    @Test func earlyGateEventsCannotExposeOrConsumeTheLiveProof() async throws {
        let s=Self.page(enter:true), p=try #require(Self.proof(s,true))
        let plain=ActionStep(id:p.stepID,action:.performElementAction(Self.id("target"),name:"AXPress"),origin:.fastPath)
        var marked=plain;marked.localVisibleMenuPurpose=p
        let request=ConfirmationRequest(id:UUID(),summary:"Review?",risk:.medium,step:marked,expiresAt:.distantFuture)
        var visible=request;visible.step=plain
        let bus=EventBus(), feed=await bus.subscribe()
        let terminal=AgentEvent.assistantSpeech("synthetic event-stream barrier")
        await bus.publish(.stepProposed(marked))
        await bus.publish(.confirmationRequested(request))
        await bus.publish(.stepFinished(marked,.skipped(reason:"preflight did not admit")))
        await bus.publish(.stepProposed(plain))
        await bus.publish(terminal)
        var read:[AgentEvent]=[]
        for await event in feed { if event == terminal { break };read.append(event) }
        #expect(read == [.stepProposed(plain),.confirmationRequested(visible),
                        .stepFinished(plain,.skipped(reason:"preflight did not admit")),.stepProposed(plain)])
        #expect(marked.localVisibleMenuPurpose?.beginExecutor(step:plain.id) == true)
        #expect(marked.localVisibleMenuPurpose?.enterAdapter() == true)
    }

    private actor Reader: AccessibilityReader, WindowBoundVisibleMenuInvoking, WindowBoundMenuExpanding {
        nonisolated let base: FakeAccessibilityReader
        let m: Mode
        var binds=0, sends=0, expansions=0
        init(_ page: AccessibilitySnapshot, _ mode: Mode) {
            m=mode; base=FakeAccessibilityReader(snapshots:[page],frontmost:mode == .lostFocus ? VisibleFullscreenReceiptTests.other : page.app)
        }
        func invokeVisibleFullscreenMenu(_ item: ScreenElement, purpose: LocalVisibleMenuPurpose) async -> VisibleWindowMenuInvocation {
            guard purpose.enterAdapter() else { return .notSent }
            binds+=1
            if m == .denied {return .notSent}
            sends+=1; return m == .uncertain ? .possiblySent : .invocationAccepted
        }
        func setMenuExpansion(_ goal: Bool,of e:ScreenElement,within w:WindowCaptureIdentity,requiring prior:BoundMenuExpansionState?)async->BoundMenuExpansionOutcome {
            expansions+=1; return .notSent
        }
        func frontmostApplication() async throws -> AppRef? { try await base.frontmostApplication() }
        func snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot { try await base.snapshot(query) }
        func element(at point: Point) async throws -> ScreenElement? { try await base.element(at:point) }
        func element(at point: Point, in app: AppRef) async throws -> ScreenElement? {
            let item = try await base.element(at:point); return item?.app?.pid == app.pid ? item : nil
        }
        func pin(_ approved: ScreenElement) async throws -> ScreenElement {
            var e = try await base.pin(approved)
            if m == .replacedParent {e.parent = ElementID(rawValue:"other-parent")}
            if m == .replacedTitle {e.title = "Delete"}
            if m == .noPressAction {e.actions=[]}
            return e
        }
        func perform(_ actionName:String,on element:ElementID) async throws {try await base.perform(actionName,on:element)}
        func setValue(_ value:String,on element:ElementID) async throws {try await base.setValue(value,on:element)}
        func focus(_ element:ElementID) async throws {try await base.focus(element)}
        nonisolated func changes(for app:AppRef?) -> AsyncStream<AccessibilityChange> {base.changes(for:app)}
    }
    @Test(arguments: Mode.allCases, [false,true])
    private func onlyThePinnedOriginalCanBeInvokedOnce(_ m:Mode,_ enter:Bool) async throws {
        let page=Self.page(enter:enter), target=try #require(page.elements.last)
        let p=try #require(Self.proof(m == .wrongPurpose ? Self.page(enter:!enter) : page,m == .wrongPurpose ? !enter : enter))
        let id=m == .wrongTarget ? Self.id("wrong") : target.id
        var step=ActionStep(id:m == .wrongStep ? UUID() : p.stepID,action:.performElementAction(id,name:m == .wrongAction ? "AXSelect" : "AXPress"),
            origin:m == .wrongOrigin ? .planner : .fastPath,
            provenance:StepProvenance(referencedElementIDs:[id],snapshotGeneration:m == .wrongGeneration ? 42 : 41))
        step.localVisibleMenuPurpose=p
        let admittedStep = step
        let host=FakeApplicationController(runningApplications:[Self.app,Self.other]), keys=FakeInputDriver(), r=Reader(page,m)
        let executor=ActionExecutor(input:keys,applications:host,accessibility:r,clock:RecordingClock(),
            style:{ActionStyle(typingMode:.fastTyping,visibility:.foreground)})
        let window=m == .wrongWindow ? WindowCaptureIdentity(pid:Self.app.pid,token:999,frame:Self.w.frame) : Self.w
        let scope: ActionWindowEvidence? = m == .noScope ? nil : .init(identity:window,rootElement:Self.id(m == .wrongRoot ? "other-root" : "root"))
        let outcome=await ActionWindowContext.$current.withValue(scope) {
            await executor.executeStep(admittedStep, approvedTarget:target,approvedDropTarget:nil,approvedApplication:Self.app)
        }
        let tried = [.accepted,.uncertain,.denied].contains(m)
        let sent = m == .accepted || m == .uncertain
        #expect(await r.binds == (tried ? 1:0))
        #expect(await r.sends == (sent ? 1:0))
        #expect(await r.expansions == 0)
        #expect(outcome.outcome != .success)
        #expect(outcome.step.id == step.id && outcome.step.action == step.action && outcome.step.localVisibleMenuPurpose == nil)
        #expect(outcome.localMenuNotice == (sent ? .effectUnverified : .blockedBeforeCommand))
        #expect(outcome.journalEffect == (sent ? nil : false))
        #expect(keys.recordedPrimitives().isEmpty && r.base.recordedActions().isEmpty && host.recordedActivatedApplications().isEmpty)
        if sent {
            let again = await ActionWindowContext.$current.withValue(scope) {
                await executor.executeStep(admittedStep, approvedTarget:target,approvedDropTarget:nil,approvedApplication:Self.app)
            }
            #expect(again.localMenuNotice == .blockedBeforeCommand && again.journalEffect == false)
            #expect(await r.sends == 1)
            #expect(await r.binds == 1)
        }
    }

    @Test func aPlainHistoricalAXPressDoesNotAcquireOrConsumeTheSpecialPort() async throws {
        let page=Self.page(enter:true), target=try #require(page.elements.last), r=Reader(page,.accepted)
        let keys=FakeInputDriver(), host=FakeApplicationController(runningApplications:[Self.app])
        let executor=ActionExecutor(input:keys,applications:host,accessibility:r,clock:RecordingClock(),
            style:{ActionStyle(typingMode:.fastTyping,visibility:.foreground)})
        let ordinary=ActionStep(id:UUID(),action:.performElementAction(target.id,name:"AXPress"),origin:.planner,
            provenance:StepProvenance(referencedElementIDs:[target.id],snapshotGeneration:41))
        let result=await ActionWindowContext.$current.withValue(ActionWindowEvidence(identity:Self.w,rootElement:Self.id("root"))) {
            await executor.executeStep(ordinary,approvedTarget:target,approvedDropTarget:nil,approvedApplication:Self.app)
        }
        #expect(result.localMenuNotice == nil && result.outcome == .success)
        #expect(await r.binds == 0)
        #expect(await r.sends == 0)
        #expect(r.base.recordedActions().count == 1 && keys.recordedPrimitives().isEmpty)
    }

    @Test(arguments: [Mode.accepted, .uncertain, .denied])
    private func localTerminalNoticeCancelsTheRestOfThePlan(_ mode: Mode) async throws {
        let page = Self.page(enter:true), target = try #require(page.elements.last)
        var marked = ActionStep(id:UUID(),action:.performElementAction(target.id,name:"AXPress"),origin:.fastPath,
            provenance:StepProvenance(referencedElementIDs:[target.id],snapshotGeneration:41))
        marked.localVisibleMenuPurpose = try #require(Self.proof(page,true,stepID:marked.id))
        let step = marked, follow = LoopTestFixtures.step(.openApplication(name:"Another"),origin:.fastPath)
        let reader = Reader(page,mode), input = FakeInputDriver()
        let applications = FakeApplicationController(runningApplications:[Self.app])
        let eventBus=EventBus(), observedSteps=await eventBus.subscribe()
        let actual = ActionExecutor(input:input,applications:applications,accessibility:reader,eventBus:eventBus,
            clock:RecordingClock(),style:{ActionStyle(typingMode:.fastTyping,visibility:.foreground)})
        let fixtureScope = ActionWindowEvidence(identity:Self.w,rootElement:Self.id("root"))
        let adapter = FakeStepExecutor(customHandler:{ next in
            await ActionWindowContext.$current.withValue(fixtureScope) {
                await actual.executeStep(next,approvedTarget:target,approvedDropTarget:nil,approvedApplication:Self.app)
            }
        })
        let observer = FakeObserver(snapshot:page)
        await observer.setObservation(ObservationUpdate(snapshot:page,generation:41))
        let confirmationID=UUID()
        let gate=FakeStepGate { candidate,_ in
            guard candidate.id == step.id else { return .allow }
            return .confirm(request:.init(id:confirmationID,summary:"Confirm this window command?",risk:.medium,
                step:candidate,expiresAt:.distantFuture),voiceConfirmationAllowed:false)
        }
        let h = LoopTestHarness(observer:observer,router:FakeTurnRouter { _,_ in .local(steps:[step,follow]) },
            gate:gate,executor:adapter,overlay:LoopFakeOverlay(confirmationBehavior:.approve()))
        let observedConfirmation=await h.eventBus.subscribe()
        await h.coordinator.runTurn(transcript:LoopTestFixtures.asked("enter full screen"))
        // These private sentinels are read only by test subscribers: no sleeps
        // or ordering assumptions about a late Task delivering the events.
        let end=UUID().uuidString
        await eventBus.publish(.assistantSpeech(end))
        await h.eventBus.publish(.assistantSpeech(end))
        var projectedSteps:[ActionStep]=[], requests:[ConfirmationRequest]=[]
        stepEvents: for await event in observedSteps {
            switch event {
            case let .stepProposed(s),let .stepFinished(s,_): projectedSteps.append(s)
            case let .assistantSpeech(text) where text == end: break stepEvents
            default: break
            }
        }
        requestEvents: for await event in observedConfirmation {
            switch event {
            case let .confirmationRequested(r): requests.append(r)
            case let .assistantSpeech(text) where text == end: break requestEvents
            default:break
            }
        }
        let display=await h.overlay.confirmationRequests
        #expect(projectedSteps == [step.withoutLocalMenuPurpose, step.withoutLocalMenuPurpose])
        #expect(requests.count == 1 && display.count == 1)
        #expect((requests+display).allSatisfy { $0.id == confirmationID && $0.step == step.withoutLocalMenuPurpose })
        #expect(await reader.binds == 1 && step.localVisibleMenuPurpose != nil)
        #expect(await adapter.executedSteps.map(\.id) == [step.id])
        let s = await h.journal.minimizedSummary()
        #expect(s.reportedEffects == 0 && s.unverifiedEffects == (mode == .denied ? 0 : 1))
        #expect(await h.overlay.completionCount == 0)
        #expect(await h.overlay.answers.isEmpty)
        let states=await h.overlay.states
        #expect(states.contains { $0.0 == .error && $0.1?.isEmpty == false })
        #expect(input.recordedPrimitives().isEmpty && applications.recordedActivatedApplications().isEmpty)
        await h.coordinator.stop()
    }

    @Test func expansionCannotActivateTheStaleForegroundEvenWithoutAWindowScope() async throws {
        let page=Self.page(enter:true), target=page.elements[2], reader=Reader(page,.lostFocus)
        let host=FakeApplicationController(runningApplications:[Self.app,Self.other]), driver=FakeInputDriver()
        let exec=ActionExecutor(input:driver,applications:host,accessibility:reader,clock:RecordingClock(),
            style:{ActionStyle(typingMode:.fastTyping,visibility:.foreground)})
        for scope in [nil, ActionWindowEvidence(identity:Self.w,rootElement:Self.id("root"))] {
            let result=await ActionWindowContext.$current.withValue(scope) {
                await exec.executeStep(ActionStep(id:UUID(),action:.performElementAction(target.id,name:"AXExpand"),origin:.planner),
                    approvedTarget:target,approvedDropTarget:nil,approvedApplication:Self.app)
            }
            #expect(result.outcome != .success && result.journalEffect == false)
        }
        #expect(await reader.expansions == 0)
        #expect(host.recordedActivatedApplications().isEmpty && driver.recordedPrimitives().isEmpty)
    }
}
