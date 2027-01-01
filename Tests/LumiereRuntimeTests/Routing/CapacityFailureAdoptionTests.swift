import Foundation
import Testing
import LumiereCore
import LumiereProviders
@testable import LumiereRuntime

/// These are the adoption decisions, not actual model or desktop operations.
/// A committed Windows planner never accepts a step without a finished event.
@Suite("An adopted output-capacity failure is terminal", .timeLimit(.minutes(1)))
struct CapacityFailureAdoptionTests {
    private static let cut = GenerationCutOff(cause: .responseCapacityExceeded)
    private static let words = "Organiza os próximos compromissos"
    private static func request(_ text: String = words) -> GenerationRequest {
        .init(messages: [.init(role: .user, content: [.text(text)])])
    }
    private static func snapshot() -> AccessibilitySnapshot {
        .init(app: .init(bundleID: "fixture", name: "Fixture", pid: 7), windowTitle: "Synthetic",
              elements: [], capturedAt: Date(), truncated: false, focusedElement: nil)
    }
    private static func parser() -> StreamingPlanParser {
        var config = StreamingPlanParserConfiguration()
        config.waitsForProviderEnd = true
        return StreamingPlanParser(configuration: config)
    }
    private static func final(_ text: String = words) -> Transcript {
        .init(id: UUID(), text: text, isFinal: true, locale: "pt-PT",
              startedAt: Date(), updatedAt: Date(), providerID: "fixture")
    }
    private static func assertCut(_ steps: AsyncThrowingStream<PlannedStep, Error>, expected: GenerationCutOff = cut) async {
        var committed: [PlannedStep] = []
        do {
            for try await step in steps { committed.append(step) }
            Issue.record("Capacity excess was treated as successful completion")
        } catch { #expect((error as? GenerationCutOff) == expected) }
        #expect(committed.isEmpty)
    }

    @Test(arguments: [true, false], [GenerationCutOff.Cause.responseCapacityExceeded, .malformedTerminal, .ambiguousChoice])
    func matchingEarlyRoundNeverReasksAfterTerminalFailure(_ failedBeforeClaim: Bool, _ cause: GenerationCutOff.Cause) async throws {
        let generator = CapacityAdoptionGenerator()
        let request = Self.request(), snapshot = Self.snapshot()
        let early = EarlyPlannerRound(request: request, snapshot: snapshot, answer: generator.generate(request))
        if failedBeforeClaim {
            generator.fail(partialAction: true, cause: cause)
            #expect(await SignalWait.poll { early.isFailed })
        }
        let adopted = early.take(for: request, on: snapshot, orElse: { generator.generate(request) })
        let events = try #require(adopted)
        if !failedBeforeClaim { generator.fail(partialAction: false, cause: cause) }
        await Self.assertCut(Self.parser().parse(events, snapshot: snapshot), expected: .init(cause: cause))
        #expect(generator.calls == 1)
    }

    @Test func aDifferentExplicitRoundDoesNotInheritAnAbandonedCapacityFailure() async throws {
        let generator = CapacityAdoptionGenerator()
        let previous = Self.request(), changed = Self.request("Pedido novo e diferente")
        let snapshot = Self.snapshot()
        let early = EarlyPlannerRound(request: previous, snapshot: snapshot, answer: generator.generate(previous))
        generator.fail(partialAction: true)
        #expect(await SignalWait.poll { early.isFailed })
        let adopted = early.take(for: changed, on: snapshot, orElse: { generator.generate(changed) })
        #expect(adopted == nil)
        let events = adopted ?? generator.generate(changed)
        var steps: [PlannedStep] = []
        for try await step in Self.parser().parse(events, snapshot: snapshot) { steps.append(step) }
        #expect(steps == [.control(.answer(.init(text: "novo", readsScreen: false)))])
        #expect(generator.calls == 2)
    }

    @Test func ordinaryRefusalAfterAdoptionStillAllowsExistingOneNewAsk() async throws {
        let generator = CapacityAdoptionGenerator()
        let request = Self.request(), snapshot = Self.snapshot()
        let early = EarlyPlannerRound(request: request, snapshot: snapshot, answer: generator.generate(request))
        let adopted = early.take(for: request, on: snapshot, orElse: { generator.generate(request) })
        let events = try #require(adopted)
        generator.refuse()
        var steps: [PlannedStep] = []
        for try await step in Self.parser().parse(events, snapshot: snapshot) { steps.append(step) }
        #expect(steps == [.control(.answer(.init(text: "novo", readsScreen: false)))])
        #expect(generator.calls == 2)
    }

    @Test(arguments: [true, false], [GenerationCutOff.Cause.responseCapacityExceeded, .malformedTerminal, .ambiguousChoice])
    func failedDraftForSameFinalIsAdoptedAndNeverBecomesSilentlyCut(_ failedBeforeClaim: Bool, _ cause: GenerationCutOff.Cause) async throws {
        let generator = CapacityAdoptionGenerator()
        let request = Self.request(), snapshot = Self.snapshot()
        let draft = SpeculativePlannerStream(request: request, partialText: Self.words, historyCount: 0,
            events: generator.generate(request), parser: Self.parser(), snapshot: snapshot, snapshotGeneration: 1)
        let mark = AdoptionProbe()
        let coordinator = SpeculativePlannerCoordinator()
        await coordinator.update(text: Self.words, report: { if case .started = $0 { mark.started() } },
                                 makeStream: { _ in draft })
        try #require(await SignalWait.poll { mark.didStart })
        if failedBeforeClaim {
            generator.fail(partialAction: true, cause: cause)
            try #require(await SignalWait.poll { draft.hasFailed })
        }
        let prepared = PreparedRoute(route: .planner, partialTranscript: Self.words, payload: .planner(request), screenGeneration: 1)
        let claimed = await coordinator.claim(for: Self.final(), prepared: prepared, snapshot: snapshot,
                                              generation: 1, historyCount: 0)
        let exactDraft = try #require(claimed)
        let taken = exactDraft.take(for: Self.words, on: snapshot, onCut: { _ in mark.cut() })
        let steps = try #require(taken)
        if !failedBeforeClaim { generator.fail(partialAction: false, cause: cause) }
        await Self.assertCut(steps, expected: .init(cause: cause))
        #expect(mark.cuts == 0)
        #expect(generator.calls == 1)
    }

    @Test func changedFinalCanGenerateNormallyAfterAbandoningFailedDraft() async throws {
        let generator = CapacityAdoptionGenerator()
        let request = Self.request(), snapshot = Self.snapshot()
        let draft = SpeculativePlannerStream(request: request, partialText: Self.words, historyCount: 0,
            events: generator.generate(request), parser: Self.parser(), snapshot: snapshot, snapshotGeneration: 1)
        let mark = AdoptionProbe()
        let coordinator = SpeculativePlannerCoordinator()
        await coordinator.update(text: Self.words, report: { if case .started = $0 { mark.started() } },
                                 makeStream: { _ in draft })
        try #require(await SignalWait.poll { mark.didStart })
        generator.fail(partialAction: true)
        try #require(await SignalWait.poll { draft.hasFailed })
        let changed = Self.final("Organiza os compromissos de amanhã")
        let prepared = PreparedRoute(route: .planner, partialTranscript: Self.words, payload: .planner(request), screenGeneration: 1)
        #expect(await coordinator.claim(for: changed, prepared: prepared, snapshot: snapshot,
                                         generation: 1, historyCount: 0) == nil)
        #expect(draft.isCancelled)
        var steps: [PlannedStep] = []
        for try await step in Self.parser().parse(generator.generate(Self.request(changed.text)), snapshot: snapshot) { steps.append(step) }
        #expect(steps == [.control(.answer(.init(text: "novo", readsScreen: false)))])
        #expect(generator.calls == 2)
    }
}

/// First call is controlled so the test chooses before/after-adoption ordering.
/// Any second generation returns a successful, distinct result. No provider
/// registry, network, secret, application or action executor is involved.
private final class CapacityAdoptionGenerator: GeneratorProvider, @unchecked Sendable {
    let id = ProviderID(rawValue: "capacity-fixture")
    let kind = ProviderKind.generator
    let displayName = "Fixture"
    let capabilities: Set<Capability> = [.textInput, .textGeneration, .streamingOutput]
    private let lock = NSLock()
    private var count = 0
    private let first = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
    var calls: Int { lock.withLock { count } }

    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        let next = lock.withLock { count += 1; return count }
        if next == 1 { return first.stream }
        return AsyncThrowingStream { continuation in
            continuation.yield(.textDelta("# fact\nanswer \"novo\"\n"))
            continuation.yield(.finished(.init(model: "fixture", total: .zero, wasCut: false)))
            continuation.finish()
        }
    }

    func fail(partialAction: Bool, cause: GenerationCutOff.Cause = .responseCapacityExceeded) {
        if partialAction { first.continuation.yield(.textDelta("press cmd+n\n")) }
        first.continuation.finish(throwing: GenerationCutOff(cause: cause))
    }

    func refuse() { first.continuation.finish(throwing: LumiereError.providerUnavailable("fixture")) }
}

private final class AdoptionProbe: @unchecked Sendable {
    private var start = false
    private var cutCount = 0
    private let lock = NSLock()
    var didStart: Bool { lock.withLock { start } }
    var cuts: Int { lock.withLock { cutCount } }
    func started() { lock.withLock { start = true } }
    func cut() { lock.withLock { cutCount += 1 } }
}
