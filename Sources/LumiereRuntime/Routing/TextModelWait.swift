import Foundation
import LumiereCore
import LumiereProviders

/// How long the planner waits for the text model before telling the person why it stopped.
///
/// Before this, the only bound was the 90 s turn limit and the transport's 60 s idle timeout, which a
/// server keeps alive with SSE comments (`: heartbeat`) while it has nothing to say: the pill stayed on
/// "thinking" with no end. Measured on 20/12/2026 through QuebraGalho: `mistral-5-flash` sent only heartbeats
/// for 29 s and then an upstream error; `muse-ember-1.1` wrote its first line in 1.9 s (reasoning "low")
/// to 6.8 s (default reasoning). `firstText` leaves twice the slowest good answer measured.
///
/// The first try of a call that earns a new one (`TextModelRetry`) waits less, `firstTextBeforeNewTry`: a call that
/// wrote nothing by then is the service's slow call, not a long answer, and the new try (on the next text model, or
/// a new connection) answers sooner than the late one would (voice test, 21/12/2026: two calls to the same model
/// waited the whole 15 s with nothing written, while its 8 answers that came wrote their first text in 1.3–5.7 s).
/// The new try keeps `firstText`. Nothing is spent twice: the late call is cancelled before the new try starts.
public struct TextModelWaitLimits: Hashable, Sendable {
    /// From the request to the first piece of text.
    public var firstText: Duration
    /// Between two pieces of text once the answer started.
    public var betweenText: Duration
    /// `firstText` for a first try, after which one new try follows; never longer than `firstText`.
    public var firstTextBeforeNewTry: Duration

    public init(firstText: Duration = .seconds(15), betweenText: Duration = .seconds(10),
                firstTextBeforeNewTry: Duration = .seconds(8)) {
        self.firstText = firstText
        self.betweenText = betweenText
        self.firstTextBeforeNewTry = firstTextBeforeNewTry
    }

    public static let `default` = TextModelWaitLimits()

    /// The limits for one call: a first try waits `firstTextBeforeNewTry` at most for its first text, the new try
    /// the whole `firstText`.
    public func forAttempt(newTry: Bool) -> TextModelWaitLimits {
        guard !newTry else { return self }
        var limits = self
        limits.firstText = min(firstText, firstTextBeforeNewTry)
        return limits
    }
}

/// The text model did not write in time; the turn ends with this reason on the pill.
public struct TextModelTimedOut: Error, Hashable, Sendable, CustomStringConvertible {
    public enum Phase: String, Hashable, Sendable {
        /// Nothing was written within `firstText`.
        case firstText
        /// The answer started, then stopped for longer than `betweenText`.
        case stalled
    }

    public let phase: Phase
    public let limit: Duration
    /// The generator's display name (QuebraGalho, OpenAI…), never a key or a URL.
    public let providerName: String

    public init(phase: Phase, limit: Duration, providerName: String) {
        self.phase = phase
        self.limit = limit
        self.providerName = providerName
    }

    public var description: String {
        "TextModelTimedOut(\(phase.rawValue), limit: \(limit), provider: \(providerName))"
    }
}

/// How one planner call went, for the log: ids, times and an outcome tag; never the prompt or the answer.
public struct TextModelCallReport: Hashable, Sendable {
    public enum Outcome: Hashable, Sendable {
        case finished
        case timedOut(TextModelTimedOut.Phase)
        case failed(String)
        case cancelled
    }

    public var providerID: String
    /// The model the server reported, when the answer finished.
    public var model: String?
    /// The planning round: 0 for the first call of a turn, then 1, 2… for each continuation.
    public var round: Int
    public var timeToFirstText: Duration?
    public var total: Duration
    public var textCharacters: Int
    public var outcome: Outcome
    /// The reasoning effort the call carried; nil when none was sent, or when the call ended before
    /// the provider reported it (the log then says `effort=?`).
    public var reasoningEffort: String?
    /// Prompt tokens the provider served from its cache; nil when the answer did not say (`cached=?`).
    public var cachedInputTokens: Int? = nil
    /// Tokens the answer cost to write, thinking included, so a call where the model thought first shows as a
    /// count far above what `chars` needs; nil when the answer did not say (`out=?`).
    public var outputTokens: Int? = nil

    /// One log line: `planner call provider=… model=… round=… first-text-ms=… total-ms=… chars=… outcome=… effort=…
    /// cached=… out=…`.
    public var logLine: String {
        let first = timeToFirstText.map { String(Self.milliseconds($0)) } ?? "none"
        let outcomeTag: String = switch outcome {
        case .finished: "finished"
        case let .timedOut(phase): "timeout-\(phase.rawValue)"
        case let .failed(kind): "failed-\(kind)"
        case .cancelled: "cancelled"
        }
        return "planner call provider=\(providerID) model=\(model ?? "?") round=\(round) "
            + "first-text-ms=\(first) total-ms=\(Self.milliseconds(total)) chars=\(textCharacters) outcome=\(outcomeTag) "
            + "effort=\(reasoningEffort ?? (outcome == .finished ? "none" : "?"))"
            + " cached=\(cachedInputTokens.map(String.init) ?? "?")"
            + " out=\(outputTokens.map(String.init) ?? "?")"
    }

    static func milliseconds(_ duration: Duration) -> Int64 {
        let parts = duration.components
        return parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000
    }

    /// A short tag for an error: its kind and HTTP status, never its message (which can quote a server).
    public static func kind(of error: Error) -> String {
        if let cut = error as? GenerationCutOff, cut.cause == .responseCapacityExceeded { return "response-capacity" }
        if error is GenerationCutOff || (error as? ChatGPTSubscriptionError) == .cutResponse { return "response-cut" }
        guard let error = error as? LumiereError else { return "other" }
        return switch error {
        case let .http(status, _): "http-\(status)"
        case .network: "network"
        case .timeout: "transport-timeout"
        case .cancelled: "cancelled"
        case .decoding: "decoding"
        case .invalidInput: "invalid-input"
        case .providerUnavailable: "unavailable"
        case .unsupported: "unsupported"
        case .missingCapability: "missing-capability"
        case .permissionDenied: "permission"
        case .system: "system"
        case .elementNotFound: "element"
        }
    }
}

/// What the watchdog reads time from and sleeps on. The real one is the continuous clock; a test hands in its
/// own, so a limit passes when the test says so and not when a loaded machine happens to get there (the same
/// idea as `InvocationPanelController`'s `watchdogSleep`). Internal: `TextModelWaitLimits` is the public side.
struct TextModelWaitClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant
    /// Returns at `deadline`, or throws `CancellationError` when the task is cancelled first.
    var sleep: @Sendable (ContinuousClock.Instant) async throws -> Void
    /// The same for something the eye follows, which the system may not put off. Nil: `sleep`.
    var sleepOnTime: (@Sendable (ContinuousClock.Instant) async throws -> Void)? = nil

    static let continuous = TextModelWaitClock(
        now: { ContinuousClock.now },
        sleep: { try await Task.sleep(until: $0, clock: .continuous) },
        sleepOnTime: { try await Task.sleep(until: $0, tolerance: .milliseconds(2), clock: .continuous) }
    )
}

/// Puts `TextModelWaitLimits` on a generation stream: past a limit the stream fails with
/// `TextModelTimedOut` and the request below is cancelled (its HTTP connection with it).
enum TextModelWait {
    /// Longest the watchdog sleeps before it reads the deadline again.
    static let recheck: Duration = .milliseconds(250)

    static func guarding(
        _ upstream: AsyncThrowingStream<GenerationEvent, Error>,
        limits: TextModelWaitLimits,
        providerID: String,
        providerName: String,
        round: Int,
        report: (@Sendable (TextModelCallReport) -> Void)?,
        clock: TextModelWaitClock = .continuous
    ) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let progress = Progress(startedAt: clock.now())
            let task = Task {
                // Both children submit observations to the same arbiter. The
                // first scheduling completion is not itself a stream outcome:
                // a reader dropping a late event used to race a timeout throw.
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        do {
                            for try await event in upstream {
                                if Task.isCancelled {
                                    await progress.cancel(at: clock.now())
                                    return
                                }
                                let decision = await progress.record(event, at: clock.now(), limits: limits)
                                switch decision {
                                case .stop: return
                                case .forward:
                                    if case .terminated = continuation.yield(event) {
                                        await progress.cancel(at: clock.now())
                                        return
                                    }
                                case .terminal:
                                    continuation.yield(event)
                                    return
                                }
                            }
                            if Task.isCancelled { await progress.cancel(at: clock.now()) }
                            else { await progress.end(at: clock.now(), limits: limits) }
                        } catch {
                            if Task.isCancelled { await progress.cancel(at: clock.now()) }
                            else { await progress.fail(error, at: clock.now(), limits: limits) }
                        }
                    }
                    group.addTask {
                        while let deadline = await progress.nextDeadline(limits) {
                            let wake = min(deadline, clock.now().advanced(by: recheck))
                            do { try Task.checkCancellation(); try await clock.sleep(wake) }
                            catch {
                                if Task.isCancelled { await progress.cancel(at: clock.now()) }
                                else { await progress.fail(error, at: clock.now(), limits: limits) }
                                return
                            }
                            if await progress.expireIfDue(limits, now: clock.now()) != nil { return }
                        }
                    }
                    await group.next()
                    group.cancelAll()
                }

                // Both tasks have unwound. A terminal receipt/error observed
                // before the deadline cannot be replaced by a later watchdog
                // wake; a deadline already won cannot be replaced by EOF.
                let resolution = await progress.resolution
                var outcome: TextModelCallReport.Outcome
                let failure: (any Error)?
                switch resolution {
                case .finished:
                    outcome = .finished
                    failure = nil
                case .eof:
                    // Retain legacy EOF semantics, without inventing a
                    // GenerationEvent.finished (Windows requires that receipt).
                    outcome = Task.isCancelled ? .cancelled : .finished
                    failure = nil
                case let .timedOut(phase):
                    outcome = .timedOut(phase)
                    failure = TextModelTimedOut(phase: phase,
                        limit: phase == .firstText ? limits.firstText : limits.betweenText,
                        providerName: providerName)
                case let .failed(error):
                    var cancelled = error is CancellationError
                    if case .cancelled? = error as? LumiereError { cancelled = true }
                    outcome = cancelled ? .cancelled : .failed(TextModelCallReport.kind(of: error))
                    failure = error
                case .open, .cancelled:
                    outcome = .cancelled
                    failure = LumiereError.cancelled
                }
                if let report {
                    let summary = await progress.summary(at: clock.now())
                    // The plan parser closes after an accepted terminal:
                    // cancellation of the consumer must not change its receipt.
                    if outcome == .cancelled, summary.completed { outcome = .finished }
                    report(TextModelCallReport(
                        providerID: providerID, model: summary.model, round: round,
                        timeToFirstText: summary.firstText, total: summary.elapsed,
                        textCharacters: summary.characters, outcome: outcome, reasoningEffort: summary.effort,
                        cachedInputTokens: summary.cached, outputTokens: summary.output
                    ))
                }
                if let failure { continuation.finish(throwing: failure) }
                else { continuation.finish() }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One resolver owns every deadline, text and terminal observation.
    /// Internal for deterministic tests of the exact actor used by guarding.
    actor Progress {
        enum Resolution: Sendable {
            case open
            case finished
            case eof
            case failed(any Error)
            case timedOut(TextModelTimedOut.Phase)
            case cancelled
        }
        enum Decision: Equatable, Sendable {
            case forward
            case terminal
            case stop
        }

        let startedAt: ContinuousClock.Instant
        private var lastText: ContinuousClock.Instant?
        private var firstText: Duration?
        private var characters = 0
        private var model: String?
        private var reasoningEffort: String?
        private var cachedInputTokens: Int?
        private var outputTokens: Int?
        private(set) var resolution: Resolution = .open
        private var completed = false
        private var resolvedAt: ContinuousClock.Instant?

        init(startedAt: ContinuousClock.Instant) {
            self.startedAt = startedAt
        }

        /// A real deadline is exact even if the watchdog task has not been
        /// scheduled. No late text or terminal can reopen a resolved call.
        func record(_ event: GenerationEvent, at now: ContinuousClock.Instant,
                    limits: TextModelWaitLimits) -> Decision {
            _ = expireIfDue(limits, now: now)
            guard case .open = resolution else { return .stop }
            switch event {
            case let .textDelta(text) where !text.isEmpty:
                if firstText == nil { firstText = startedAt.duration(to: now) }
                lastText = now
                characters += text.count
            case let .finished(usage):
                model = usage.model
                reasoningEffort = usage.reasoningEffort
                cachedInputTokens = usage.cachedInputTokens
                outputTokens = usage.outputTokens
                if usage.wasCut == true {
                    resolve(.failed(GenerationCutOff()), at: now)
                    return .stop
                }
                completed = true
                resolve(.finished, at: now)
                return .terminal
            case .textDelta:
                break
            }
            return .forward
        }

        func end(at now: ContinuousClock.Instant, limits: TextModelWaitLimits) {
            _ = expireIfDue(limits, now: now)
            resolve(.eof, at: now)
        }

        func fail(_ error: any Error, at now: ContinuousClock.Instant, limits: TextModelWaitLimits) {
            _ = expireIfDue(limits, now: now)
            resolve(.failed(error), at: now)
        }

        func cancel(at now: ContinuousClock.Instant) {
            resolve(.cancelled, at: now)
        }

        private func resolve(_ result: Resolution, at now: ContinuousClock.Instant) {
            guard case .open = resolution else { return }
            resolution = result
            resolvedAt = now
        }

        func nextDeadline(_ limits: TextModelWaitLimits) -> ContinuousClock.Instant? {
            guard case .open = resolution else { return nil }
            if let lastText { return lastText.advanced(by: limits.betweenText) }
            return startedAt.advanced(by: limits.firstText)
        }

        @discardableResult
        func expireIfDue(_ limits: TextModelWaitLimits, now: ContinuousClock.Instant) -> TextModelTimedOut.Phase? {
            guard let deadline = nextDeadline(limits), now >= deadline else { return nil }
            let phase: TextModelTimedOut.Phase = lastText == nil ? .firstText : .stalled
            resolve(.timedOut(phase), at: now)
            return phase
        }

        func summary(at now: ContinuousClock.Instant) -> (model: String?, firstText: Duration?, elapsed: Duration, characters: Int, completed: Bool, effort: String?, cached: Int?, output: Int?) {
            (model, firstText, startedAt.duration(to: resolvedAt ?? now), characters, completed, reasoningEffort, cachedInputTokens, outputTokens)
        }
    }

}
