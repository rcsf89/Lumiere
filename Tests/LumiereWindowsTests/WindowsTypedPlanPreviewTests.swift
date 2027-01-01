import Foundation
import Testing
import LumiereCore
@testable import LumiereWindows

@Suite("R11 explicit typed-only local plan")
struct WindowsTypedPlanPreviewTests {
    @Test func exactPureGrammarCrossCheck() throws {
        for (text, step): (String, WindowsTypedPlanPreview.Step) in [
            ("/plano sobe", .scrollUp), ("/PLAN SCROLL UP", .scrollUp),
            ("/plano  DESCE A PÁGINA", .scrollDown), ("/plan scroll down", .scrollDown),
            ("/plan press Tab", .tab), ("/plano pressiona Tab", .tab),
            ("/plano abre ChROME", .openNamedApp("ChROME")),
            ("/plan OPEN Microsoft Word", .openNamedApp("Microsoft Word"))
        ] { #expect(try #require(WindowsTypedPlanPreview.parse(text)).step == step) }
        #expect(try #require(WindowsTypedPlanPreview.parse("/plano desce a pa\u{301}gina")).step == .scrollDown)
    }

    @Test func unsupportedOrCompoundCommandsStayLocalAndUnactionable() throws {
        for arg in ["", ":", " scroll down and click", " scroll down; open Word", " press Enter",
                    " open", " open Chorme", " open mail or word", " abrir o primeiro", " click accept",
                    " open file.exe", " open https://example.test/secret", " open /tmp/private",
                    " type PRIVATE_SENTINEL", " save transaction", "  ", "\u{0000}scroll up",
                    "\topen Word", " scroll\nup", " press\u{200d} Tab", " open " + String(repeating: "W", count: 300)] {
            let item = try #require(WindowsTypedPlanPreview.parse("/plan" + arg))
            #expect(item.step == .unsupported)
            #expect(!item.message(language: .english).contains("PRIVATE_SENTINEL"))
        }
        for typo in ["／plan scroll down", "/ plan scroll down", "/pl\u{200b}an scroll down", "\u{200b}/plan open Word", "/pl\u{0}an scroll down"] {
            #expect(try #require(WindowsTypedPlanPreview.parse(typo)).step == .unsupported)
        }
        for ordinary in ["plan scroll down", "/planner", "/planos locais", "/watch pedido", "/guia Guardar", "press Tab"] {
            #expect(WindowsTypedPlanPreview.parse(ordinary) == nil)
        }
    }

    private final class Display: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        func post(_ text: String, _ ticket: UInt64) { lock.withLock { values.append("\(ticket):" + text) } }
        var posts: [String] { lock.withLock { values } }
    }

    @Test func onlyExistingIdleStateIsReadAndDisablingSessionDropsPendingPreview() async throws {
        let plan = try #require(WindowsTypedPlanPreview.parse("/plan open Spotify"))
        let entered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        let gate = WindowsTrainingAdmission(), panel = Display()
        let pending = plan.presentIfIdle(ticket: 17, gate: gate, language: .english, existingIsIdle: {
            entered.continuation.yield(())
            for await _ in release.stream { break }
            return true
        }, display: panel.post)
        let job = try #require(pending)
        var signal = entered.stream.makeAsyncIterator()
        _ = await signal.next()
        gate.setSessionAvailable(false); gate.setSessionAvailable(true)
        release.continuation.yield(()); release.continuation.finish(); entered.continuation.finish()
        await job.value
        #expect(panel.posts.isEmpty)
        let pendingNext = plan.presentIfIdle(ticket: 18, gate: gate, language: .english, existingIsIdle: { true }, display: panel.post)
        let next = try #require(pendingNext)
        await next.value
        #expect(panel.posts == ["18:" + plan.message(language: .english)])
    }

    @Test func distinctNewRealAdmissionInvalidatesWaitingPreview() async throws {
        let plan = try #require(WindowsTypedPlanPreview.parse("/plan open Excel"))
        let entered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        let gate = WindowsTrainingAdmission(), panel = Display()
        let pending = plan.presentIfIdle(ticket: 31, gate: gate, language: .english, existingIsIdle: {
            entered.continuation.yield(())
            for await _ in release.stream { break }
            return true
        }, display: panel.post)
        let old = try #require(pending)
        var signal = entered.stream.makeAsyncIterator(); _ = await signal.next()
        // A *real* input is admitted synchronously before its work/its own answer starts.
        let replacement = try #require(gate.beginReal(.task))
        release.continuation.yield(()); release.continuation.finish(); entered.continuation.finish()
        await old.value
        #expect(panel.posts.isEmpty)
        gate.finishReal(replacement)
    }

    @Test func zeroTicketBusyAndClosedNeverAskForARealResource() throws {
        let plan = try #require(WindowsTypedPlanPreview.parse("/plano desce"))
        let gate = WindowsTrainingAdmission(), panel = Display()
        let mustNotRead: @Sendable () async -> Bool = { Issue.record("must not inspect or construct a session"); return false }
        #expect(plan.presentIfIdle(ticket: 0, gate: gate, language: .portuguese, existingIsIdle: mustNotRead, display: panel.post) == nil)
        let real = try #require(gate.beginReal(.task))
        #expect(plan.presentIfIdle(ticket: 2, gate: gate, language: .portuguese, existingIsIdle: mustNotRead, display: panel.post) == nil)
        gate.finishReal(real); gate.close()
        #expect(plan.presentIfIdle(ticket: 3, gate: gate, language: .portuguese, existingIsIdle: mustNotRead, display: panel.post) == nil)
        #expect(panel.posts == ["2:" + WindowsTypedPlanPreview.busyMessage(language: .portuguese)])
    }

    @Test func translatedDisplayCannotClaimExecutionOrInviteConfirmation() throws {
        let noop = try #require(WindowsTypedPlanPreview.parse("/plan scroll down later"))
        let action = try #require(WindowsTypedPlanPreview.parse("/plan open Spotify"))
        let actionMessages = InterfaceLanguage.allCases.map { action.message(language: $0) }
        #expect(Set(actionMessages).count == 7)
        for (msg, language) in zip(actionMessages, InterfaceLanguage.allCases) {
            #expect(msg.contains("Spotify") && msg.split(separator: "\n").count == 3)
            #expect(msg.split(separator: "\n").last == noop.message(language: language).split(separator: "\n").last)
        }
        #expect(action.message(language: .portuguese) == "Simulação local\nTentaria abrir Spotify\nNada foi executado.")
        #expect(!noop.message(language: .english).contains("later"))
    }
}
