import Foundation
import Testing
import LumiereCore
import LumiereProviders
@testable import LumiereRuntime

/// Exercise the same resolver used by guarding, at virtual instants, plus
/// the actual guarded stream with a manually advanced watchdog clock.
@Suite("Deterministic model terminal and deadline arbitration", .timeLimit(.minutes(1)))
struct TextModelTerminalArbitrationTests {
    private static let limits = TextModelWaitLimits(firstText: .milliseconds(100), betweenText: .milliseconds(100))
    private static let cut = GenerationCutOff(cause: .responseCapacityExceeded)
    private static let complete = GenerationEvent.finished(.init(model: "fixture", total: .zero, wasCut: false))

    @Test(arguments: [GenerationCutOff.Cause.responseCapacityExceeded, .malformedTerminal, .ambiguousChoice])
    func observedCutBeforeDeadlineIsIrrevocableEvenIfTheWatchdogWakesLater(_ cause: GenerationCutOff.Cause) async {
        let start = ContinuousClock.now
        let progress = TextModelWait.Progress(startedAt: start)
        let cut = GenerationCutOff(cause: cause)
        await progress.fail(cut, at: start.advanced(by: .milliseconds(99)), limits: Self.limits)
        #expect(await progress.expireIfDue(Self.limits, now: start.advanced(by: .milliseconds(100))) == nil)
        #expect(await progress.record(Self.complete, at: start.advanced(by: .milliseconds(101)), limits: Self.limits) == .stop)
        if case let .failed(error) = await progress.resolution {
            #expect((error as? GenerationCutOff) == cut)
        } else { Issue.record("A previously recorded terminal failure was overwritten") }
        let summary = await progress.summary(at: start.advanced(by: .milliseconds(200)))
        #expect(summary.elapsed == .milliseconds(99))
        #expect(!summary.completed)
    }

    @Test(arguments: [true, false])
    func actualDeadlineWinsEvenIfTheReaderRunsBeforeTheWatchdog(_ readerFirst: Bool) async {
        let start = ContinuousClock.now
        let progress = TextModelWait.Progress(startedAt: start)
        let deadline = start.advanced(by: .milliseconds(100))
        if readerFirst {
            #expect(await progress.record(.textDelta("late"), at: deadline, limits: Self.limits) == .stop)
            #expect(await progress.expireIfDue(Self.limits, now: deadline) == nil)
        } else {
            #expect(await progress.expireIfDue(Self.limits, now: deadline) == .firstText)
            #expect(await progress.record(.textDelta("late"), at: deadline, limits: Self.limits) == .stop)
        }
        await progress.fail(Self.cut, at: deadline, limits: Self.limits)
        await progress.end(at: deadline, limits: Self.limits)
        if case let .timedOut(phase) = await progress.resolution {
            #expect(phase == .firstText)
        } else { Issue.record("A resolved timeout was overwritten") }
        #expect(await progress.summary(at: deadline).characters == 0)
    }

    @Test func validTerminalBeforeDeadlineWinsEvenIfTheProducerKeepsThePipeOpen() async {
        let start = ContinuousClock.now
        let progress = TextModelWait.Progress(startedAt: start)
        #expect(await progress.record(Self.complete, at: start.advanced(by: .milliseconds(99)), limits: Self.limits) == .terminal)
        #expect(await progress.expireIfDue(Self.limits, now: start.advanced(by: .milliseconds(100))) == nil)
        if case .finished = await progress.resolution {} else { Issue.record("Valid terminal lost to watchdog") }
        #expect(await progress.summary(at: start).completed)
    }

    @Test(arguments: [GenerationCutOff.Cause.responseCapacityExceeded, .malformedTerminal, .ambiguousChoice])
    func realGuardPassesExactTypedErrorWithoutAnotherRequest(_ cause: GenerationCutOff.Cause) async {
        let clock = ManualWaitClock()
        let (source, input) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        let guarded = TextModelWait.guarding(source, limits: Self.limits, providerID: "fixture",
            providerName: "Fixture", round: 1, report: nil, clock: clock.waitClock)
        let cut = GenerationCutOff(cause: cause)
        input.finish(throwing: cut)
        do {
            for try await _ in guarded { Issue.record("Error emitted a generation event") }
            Issue.record("Error turned into normal EOF")
        } catch {
            #expect((error as? GenerationCutOff) == cut)
            #expect(!TextModelRetry.isLate(error))
        }
    }

    @Test func realGuardCannotTurnALateEventIntoSuccessfulEOF() async throws {
        let clock = ManualWaitClock()
        let (source, input) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        let guarded = TextModelWait.guarding(source, limits: Self.limits, providerID: "fixture",
            providerName: "Fixture", round: 2, report: nil, clock: clock.waitClock)
        let consumer = Task { () -> (events: [GenerationEvent], error: (any Error)?) in
            var events: [GenerationEvent] = []
            do {
                for try await event in guarded { events.append(event) }
                return (events, nil)
            } catch { return (events, error) }
        }
        try #require(await SignalWait.poll { clock.sleeperCount > 0 })
        #expect(clock.advanceToNextWake())
        // At the same virtual instant, the reader and watchdog may both run.
        // Neither task's scheduling order can turn this into a successful EOF.
        input.yield(.textDelta("press cmd+n\n"))
        input.finish(throwing: Self.cut)
        let result = await consumer.value
        #expect(result.events.isEmpty)
        let failure = try #require(result.error as? TextModelTimedOut)
        #expect(failure.phase == .firstText)
        #expect(TextModelRetry.isLate(failure))
    }

    @Test func realGuardAcceptsOneTerminalWithoutWaitingForExtraBytes() async throws {
        let clock = ManualWaitClock()
        let (source, input) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        defer { input.finish() }
        let guarded = TextModelWait.guarding(source, limits: Self.limits, providerID: "fixture",
            providerName: "Fixture", round: 3, report: nil, clock: clock.waitClock)
        input.yield(Self.complete)
        var events: [GenerationEvent] = []
        for try await event in guarded { events.append(event) }
        #expect(events == [Self.complete])
    }
}
