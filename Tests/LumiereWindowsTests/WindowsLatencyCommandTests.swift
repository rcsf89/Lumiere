import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime
@testable import LumiereWindows

@Suite("R11 explicit local latency diagnostic")
struct WindowsLatencyCommandTests {
    @Test func typedMarkersAreBoundedExactAndNonExecuting() {
        for marker in ["/latency", "/LATÊNCIA", "/Latencia", "/late\u{302}ncia"] {
            #expect(WindowsLatencyCommand.parse(marker + " iniciar") == .control(.start))
            #expect(WindowsLatencyCommand.parse(marker + " show") == .control(.show))
            #expect(WindowsLatencyCommand.parse(marker + " parar") == .control(.stop))
            for bad in ["", ":", " show and describe", " show\nadditional", "\tshow",
                        " s\u{200b}how", " " + String(repeating: "a", count: 150)] {
                #expect(WindowsLatencyCommand.parse(marker + bad) == .invalid)
            }
        }
        // Actual accent in latência is ê (encoded with explicit combining circumflex).
        for malformed in ["/ latency show", "/la\u{200d}tency show", "／latency show", "\u{0000}/latency show"] {
            #expect(WindowsLatencyCommand.parse(malformed) == .invalid)
        }
        for ordinary in ["/latencies", "/latencytest", "latency show", "/plan scroll down", "/guia Guardar"] {
            #expect(WindowsLatencyCommand.parse(ordinary) == nil)
        }
    }

    private func currentCheck(_ gate: WindowsTrainingAdmission) throws -> UUID {
        guard case let .check(id) = gate.beginLocalTextCheck() else { throw TestError.noAdmission }
        return id
    }
    private enum TestError: Error { case noAdmission }

    @Test func newerLocalOrRealRequestRevokesOldMutationAndOnlyOneUpdateIsAdmitted() throws {
        let gate = WindowsTrainingAdmission()
        let old = try currentCheck(gate)
        let fresh = try currentCheck(gate)
        let oldAuth = gate.latencyAuthorization(check: old)
        let freshAuth = gate.latencyAuthorization(check: fresh)
        #expect(oldAuth.performIfCurrent { Issue.record("stale local mutation"); return .started } == nil)
        #expect(freshAuth.performIfCurrent { .started } == .started)
        #expect(freshAuth.performIfCurrent { Issue.record("duplicate mutation"); return .stopped } == nil)
        var painted = false
        gate.finishTrainingCheck(old, sessionIdle: true) { _ in painted = true }
        #expect(!painted)
        let real = try #require(gate.beginReal(.task))
        gate.finishTrainingCheck(fresh, sessionIdle: true) { _ in painted = true }
        #expect(!painted)
        gate.finishReal(real)
        let later = try currentCheck(gate)
        let stop = try #require(gate.beginReal(.stop))
        let denied = gate.latencyAuthorization(check: later)
        #expect(denied.performIfCurrent { Issue.record("admission after Stop"); return .started } == nil)
        gate.finishReal(stop, voiceStopped: true)
    }

    @Test func lockUnlockAndClosureCannotReviveLocalAdmission() throws {
        let gate = WindowsTrainingAdmission()
        let original = try currentCheck(gate)
        gate.setSessionAvailable(false); gate.setSessionAvailable(true)
        #expect(gate.latencyAuthorization(check: original).performIfCurrent { Issue.record("post-lock mutation"); return .started } == nil)
        let other = try currentCheck(gate)
        gate.close()
        #expect(gate.latencyAuthorization(check: other).performIfCurrent { Issue.record("post-close mutation"); return .stopped } == nil)
    }

    @Test func lostNativeControlTicketCannotMutateCoordinator() throws {
        let gate = WindowsTrainingAdmission()
        let check = try currentCheck(gate)
        let denied = gate.latencyAuthorization(check: check, nativeControl: { false })
        #expect(denied.performIfCurrent {
            Issue.record("Swift probe must stay unchanged when native admission fails")
            return .started
        } == nil)
        let same = gate.latencyAuthorization(check: check)
        #expect(same.performIfCurrent { Issue.record("a lost native admission must not retry"); return .started } == nil)
        let fresh = try currentCheck(gate)
        let allowed = gate.latencyAuthorization(check: fresh, nativeControl: { true })
        #expect(allowed.performIfCurrent { .started } == .started)
    }

    @Test func nativeBridgeRejectsMalformedCountsAndInventedMissingPercentiles() throws {
        #expect(WindowsCompositorLatency(enabled: 2, retained: 0, observed: 0, notObserved: 0, p50Ms: 0, p95Ms: 0) == nil)
        #expect(WindowsCompositorLatency(enabled: 1, retained: 129, observed: 1, notObserved: 128, p50Ms: 1, p95Ms: 2) == nil)
        #expect(WindowsCompositorLatency(enabled: 1, retained: 0, observed: 1, notObserved: 0, p50Ms: 1, p95Ms: 2) == nil)
        #expect(WindowsCompositorLatency(enabled: 1, retained: 3, observed: 2, notObserved: 0, p50Ms: 1, p95Ms: 2) == nil)
        #expect(WindowsCompositorLatency(enabled: 0, retained: 1, observed: 1, notObserved: 0, p50Ms: 1, p95Ms: 2) == nil)
        #expect(WindowsCompositorLatency(enabled: 1, retained: 2, observed: 1, notObserved: 1, p50Ms: .nan, p95Ms: 1) == nil)
        #expect(WindowsCompositorLatency(enabled: 1, retained: 2, observed: 1, notObserved: 1, p50Ms: 3, p95Ms: 1) == nil)
        #expect(WindowsCompositorLatency(enabled: 1, retained: 2, observed: 0, notObserved: 2, p50Ms: 0, p95Ms: 1) == nil)
        let missing = try #require(WindowsCompositorLatency(enabled: 1, retained: 2, observed: 0, notObserved: 2, p50Ms: 0, p95Ms: 0))
        #expect(missing.enabled && missing.notObserved == 2 && missing.p50Ms == nil && missing.p95Ms == nil)
    }

    @Test func nativeSectionInAllSevenLanguagesIsDistinctFromSwiftAndExplicitlyNotADisplayTimestamp() throws {
        let snapshot = SessionLatencyWindow(capacity: 3).snapshot()
        let measured = try #require(WindowsCompositorLatency(enabled: 1, retained: 10, observed: 8, notObserved: 2,
                                                              p50Ms: 2.5, p95Ms: 7.25))
        let missing = try #require(WindowsCompositorLatency(enabled: 1, retained: 2, observed: 0, notObserved: 2,
                                                             p50Ms: 0, p95Ms: 0))
        let off = try #require(WindowsCompositorLatency(enabled: 0, retained: 0, observed: 0, notObserved: 0,
                                                         p50Ms: 0, p95Ms: 0))
        let command = WindowsLatencyCommand.control(.show)
        for language in InterfaceLanguage.allCases {
            let text = command.message(.report(snapshot), language: language, native: measured, includeNative: true)
            #expect(text.contains("10/128") && text.contains("8/2") &&
                    text.contains("p50 2.500 ms") && text.contains("p95 7.250 ms"))
            #expect(text.contains("UpdateLayeredWindow"))
            let missingText = command.message(.report(snapshot), language: language, native: missing, includeNative: true)
            #expect(missingText.contains("2/128") && missingText.contains("0/2") && missingText.contains("p50 — ms"))
            let disabled = command.message(.report(snapshot), language: language, native: off, includeNative: true)
            #expect(!disabled.contains("0/128") && !disabled.contains("UpdateLayeredWindow"))
            #expect(disabled != command.message(.report(snapshot), language: language))
        }
    }

    @Test func presentationContainsOnlyFixedLocalAggregateFieldsInEveryLanguage() {
        let start = ContinuousClock.now
        var probe = SessionLatencyWindow(capacity: 3)
        probe.begin(generation: 97812, at: start)
        probe.mark(.inputToFirstPlannerPreview, generation: 97812, at: start.advanced(by: .milliseconds(2)))
        probe.mark(.inputToReplySubmission, generation: 97812, at: start.advanced(by: .milliseconds(5)))
        probe.end(generation: 97812)
        probe.begin(generation: 97813, at: start)
        probe.end(generation: 97813)
        let snapshot = probe.snapshot()
        let command = WindowsLatencyCommand.control(.show)
        let reports = InterfaceLanguage.allCases.map { command.message(.report(snapshot), language: $0) }
        #expect(Set(reports).count == 7)
        for text in reports {
            #expect(text.contains("2/3") && text.contains("1/1") && text.contains("0/2"))
            #expect(text.contains("p50 5.000 ms") && text.contains("p95 5.000 ms"))
            #expect(text.contains("p50 — ms") && text.contains("p95 — ms"))
            #expect(!text.contains("97812") && !text.contains("97813") && !text.contains("inputTo"))
            let lines = text.split(separator: "\n")
            #expect(lines.count == 18)
            #expect(lines.contains("p50 2.000 ms · p95 2.000 ms"))
        }
        for language in InterfaceLanguage.allCases {
            #expect(!WindowsLatencyCommand.invalid.message(.unavailable, language: language).isEmpty)
            let texts = [SessionLatencyControlResult.started, .disabled, .stopped, .unavailable].map {
                command.message($0, language: language)
            }
            #expect(Set(texts).count == 4)
        }
    }
}
