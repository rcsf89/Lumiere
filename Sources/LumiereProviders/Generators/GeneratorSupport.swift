import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import LumiereCore

/// Shared portable helpers for streaming HTTP generators.
enum GeneratorSupport {
    /// Maximum length for redacted HTTP or mid-stream error previews.
    static let errorPreviewLimit = 300

    /// Joins `baseURL` with `pathComponents` and optional `queryItems` without force-unwrapping.
    static func makeURL(
        baseURL: URL,
        appending pathComponents: [String],
        queryItems: [URLQueryItem] = []
    ) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw LumiereError.invalidInput("Invalid provider base URL")
        }

        let existingSegments = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        let appendedSegments = pathComponents
            .flatMap { $0.split(separator: "/", omittingEmptySubsequences: true).map(String.init) }
        let allSegments = existingSegments + appendedSegments
        components.path = "/" + allSegments.joined(separator: "/")

        components.queryItems = queryItems.isEmpty ? nil : queryItems
        components.fragment = nil

        guard let url = components.url else {
            throw LumiereError.invalidInput("Failed to construct provider endpoint URL")
        }
        return url
    }

    /// Joins path components onto `baseURL`, avoiding duplicating a trailing suffix already present.
    static func makeURL(
        baseURL: URL,
        suffix: [String],
        deduplicatingLastExisting existingSuffix: [String] = [],
        queryItems: [URLQueryItem] = []
    ) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw LumiereError.invalidInput("Invalid provider base URL")
        }

        var existingSegments = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        if !suffix.isEmpty, existingSegments.count >= suffix.count,
           Array(existingSegments.suffix(suffix.count)) == suffix {
            // Base URL already points directly at the full endpoint path.
            components.path = "/" + existingSegments.joined(separator: "/")
        } else {
            if !existingSuffix.isEmpty,
               existingSegments.count >= existingSuffix.count,
               Array(existingSegments.suffix(existingSuffix.count)) == existingSuffix {
                existingSegments.removeLast(existingSuffix.count)
            }
            components.path = "/" + (existingSegments + suffix).joined(separator: "/")
        }

        // Discard inherited query items and fragments so keys in baseURL never leak into requests.
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        components.fragment = nil

        guard let url = components.url else {
            throw LumiereError.invalidInput("Failed to construct provider endpoint URL")
        }
        return url
    }

    /// Scrubs any literal configured secret, applies pattern redaction, and caps length at `limit`.
    static func preview(
        _ text: String,
        limit: Int = errorPreviewLimit,
        apiKey: Secret? = nil
    ) -> String {
        var scrubbed = text
        if let revealed = apiKey?.reveal(), !revealed.isEmpty {
            scrubbed = scrubbed.replacingOccurrences(of: revealed, with: "<redacted>")
        }
        let redacted = Redactor.redact(scrubbed)
        return String(redacted.prefix(max(0, limit)))
    }

    /// Converts a raw error payload or message into a redacted, truncated `LumiereError`.
    static func mapErrorPayload(
        status: Int?,
        message: String,
        fallbackProvider: String,
        apiKey: Secret? = nil
    ) -> LumiereError {
        let redactedPreview = preview(message, limit: errorPreviewLimit, apiKey: apiKey)
        if let status {
            return .http(status: status, bodyPreview: redactedPreview)
        }
        let detail = redactedPreview.isEmpty ? fallbackProvider : redactedPreview
        return .providerUnavailable(detail)
    }

    /// Ensures any string-bearing `LumiereError` preview is redacted (including literal key
    /// value) and capped at 300 characters, and translates URL/cancellation errors.
    static func normalizeError(
        _ error: any Error,
        cancelled: Bool,
        apiKey: Secret? = nil
    ) -> any Error {
        if cancelled || error is CancellationError {
            return LumiereError.cancelled
        }
        // Preserve the terminal cut: recasting it as a network error would permit provider fallback.
        if let cut = error as? GenerationCutOff { return cut }
        if let geminiError = error as? GeminiGeneratorError {
            // Typed generator errors pass through, with the model name scrubbed like any
            // other string-bearing error (it must never carry a secret or a URL).
            switch geminiError {
            case let .modelNotFound(model):
                return GeminiGeneratorError.modelNotFound(
                    model: preview(model, limit: errorPreviewLimit, apiKey: apiKey)
                )
            }
        }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled {
                return LumiereError.cancelled
            }
            if urlError.code == .timedOut {
                return LumiereError.timeout
            }
            return LumiereError.network(
                preview(urlError.localizedDescription, limit: errorPreviewLimit, apiKey: apiKey)
            )
        }
        if let lumiereError = error as? LumiereError {
            switch lumiereError {
            case let .http(status, bodyPreview):
                return LumiereError.http(
                    status: status,
                    bodyPreview: preview(bodyPreview, limit: errorPreviewLimit, apiKey: apiKey)
                )
            case let .network(message):
                return LumiereError.network(
                    preview(message, limit: errorPreviewLimit, apiKey: apiKey)
                )
            case let .providerUnavailable(message):
                return LumiereError.providerUnavailable(
                    preview(message, limit: errorPreviewLimit, apiKey: apiKey)
                )
            case let .decoding(message):
                return LumiereError.decoding(
                    preview(message, limit: errorPreviewLimit, apiKey: apiKey)
                )
            case let .invalidInput(message):
                return LumiereError.invalidInput(
                    preview(message, limit: errorPreviewLimit, apiKey: apiKey)
                )
            case let .unsupported(message):
                return LumiereError.unsupported(
                    preview(message, limit: errorPreviewLimit, apiKey: apiKey)
                )
            case let .system(operation, code):
                return LumiereError.system(
                    operation: preview(operation, limit: errorPreviewLimit, apiKey: apiKey),
                    code: code
                )
            case let .missingCapability(message):
                return LumiereError.missingCapability(
                    preview(message, limit: errorPreviewLimit, apiKey: apiKey)
                )
            case let .permissionDenied(permission):
                return LumiereError.permissionDenied(permission)
            case let .elementNotFound(elementID):
                return LumiereError.elementNotFound(elementID)
            case .timeout:
                return LumiereError.timeout
            case .cancelled:
                return LumiereError.cancelled
            }
        }
        return LumiereError.network(
            preview(String(describing: error), limit: errorPreviewLimit, apiKey: apiKey)
        )
    }

    /// Encodes a `JSONObject` dictionary using `JSONSerialization`, rejecting invalid objects cleanly.
    static func encodeJSON(_ object: [String: Any]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object) else {
            throw LumiereError.invalidInput("Request payload is not valid JSON")
        }
        do {
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        } catch {
            throw LumiereError.invalidInput("Failed to encode request JSON: \(error.localizedDescription)")
        }
    }

    /// Parses a JSON object from a raw string (e.g., a JSON Schema string for tool parameters).
    static func parseJSONObject(from string: String, field: String) throws -> [String: Any] {
        guard let data = string.data(using: .utf8) else {
            throw LumiereError.invalidInput("Invalid UTF-8 in \(field)")
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw LumiereError.invalidInput("Invalid JSON in \(field): \(error.localizedDescription)")
        }
        guard let object = parsed as? [String: Any] else {
            throw LumiereError.invalidInput("Expected JSON object in \(field)")
        }
        return object
    }

    /// Parses a JSON object from SSE `data`.
    static func parseSSEJSON(
        _ dataString: String,
        provider: String,
        apiKey: Secret? = nil
    ) throws -> [String: Any] {
        guard let data = dataString.data(using: .utf8) else {
            throw LumiereError.decoding("\(provider) SSE payload was not valid UTF-8")
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data)
        } catch {
            let redactedPreview = preview(dataString, limit: errorPreviewLimit, apiKey: apiKey)
            throw LumiereError.decoding("\(provider) SSE JSON error: \(redactedPreview)")
        }
        guard let object = parsed as? [String: Any] else {
            let redactedPreview = preview(dataString, limit: errorPreviewLimit, apiKey: apiKey)
            throw LumiereError.decoding("\(provider) SSE payload was not a JSON object: \(redactedPreview)")
        }
        return object
    }

    /// Extracts an integer from an optional JSON numeric value.
    static func intValue(_ value: Any?) -> Int? {
        if let int = value as? Int {
            return int
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        return nil
    }

    /// Extracts an HTTP error status (`400..<600`) from an integer or ASCII-numeric string.
    static func httpStatusValue(_ value: Any?) -> Int? {
        let candidate: Int?
        if let numeric = intValue(value) {
            candidate = numeric
        } else if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && $0.isNumber }) {
                candidate = Int(trimmed)
            } else {
                candidate = nil
            }
        } else {
            candidate = nil
        }
        return candidate.flatMap { (400..<600).contains($0) ? $0 : nil }
    }

    /// Builds a `data:<mime>;base64,<data>` URL for inline image payloads.
    static func dataURL(for image: ImagePayload) -> String {
        "data:\(image.mimeType);base64,\(image.data.base64EncodedString())"
    }

    /// Concatenates all `.text` parts across `.system` messages.
    static func systemText(from messages: [ChatMessage]) -> String? {
        let joined = messages
            .filter { $0.role == .system }
            .flatMap { message in
                message.content.compactMap { part -> String? in
                    if case let .text(text) = part { return text }
                    return nil
                }
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        return joined.isEmpty ? nil : joined
    }

    /// Inspect only the event kind and emptiness for an enabled diagnostic; never store the text.
    private static func carriesText<Event>(_ event: Event) -> Bool {
        if let plain = event as? GenerationEvent, case let .textDelta(text) = plain { return !text.isEmpty }
        if let rich = event as? RichGenerationEvent, case let .textDelta(text) = rich { return !text.isEmpty }
        return false
    }

    /// Runs a streaming request over `HTTPTransport`, wiring immediate task cancellation,
    /// SSE framing/terminator validation, and normalized redacted errors.
    ///
    /// `httpErrorMapper`, when provided, may translate a raw error (typically a transport
    /// `LumiereError.http`) into a typed provider error before generic normalization;
    /// returning `nil` keeps the normalized error. It is never consulted after cancellation.
    static func runStream<Event: Sendable>(
        providerName: String,
        apiKey: Secret? = nil,
        requiredTerminator: String? = nil,
        buildRequest: @escaping @Sendable () async throws -> HTTPRequest,
        transport: any HTTPTransport,
        initialModel: String,
        reasoningEffort: String? = nil,
        limits: ResponseStreamingLimits = .standard,
        httpErrorMapper: (@Sendable (any Error) async -> (any Error)?)? = nil,
        processEvent: @escaping @Sendable (SSEEvent, inout StreamState) throws -> StreamStep<Event>,
        finalize: @escaping @Sendable (inout StreamState) -> [Event]
    ) -> AsyncThrowingStream<Event, Error> {
        let alreadyCancelled = Task.isCancelled
        let attempt = ProviderAttemptMeasurements.current?.begin()
        return AsyncThrowingStream { continuation in
            if alreadyCancelled {
                attempt?.mark(.end(.cancelled))
                continuation.finish(throwing: LumiereError.cancelled)
                return
            }

            let task = Task {
                let clock = ContinuousClock()
                let startedAt = clock.now
                var state = StreamState(model: initialModel, startedAt: startedAt, apiKey: apiKey)
                state.reasoningEffort = reasoningEffort
                var parser = SSEParser()
                var budget = ResponseStreamingBudget(limits)
                var address: URL?
                var pendingFirstText = attempt
                func publish(_ event: Event) throws {
                    if Task.isCancelled { throw LumiereError.cancelled }
                    let delivery = continuation.yield(event)
                    if case .terminated = delivery { throw LumiereError.cancelled }
                    if let probe = pendingFirstText, case .enqueued = delivery, carriesText(event) {
                        probe.mark(.firstEnqueuedText)
                        pendingFirstText = nil
                    }
                }

                do {
                    if Task.isCancelled {
                        throw LumiereError.cancelled
                    }

                    let httpRequest = try await buildRequest()
                    if Task.isCancelled {
                        throw LumiereError.cancelled
                    }

                    address = httpRequest.url
                    let byteStream: AsyncThrowingStream<Data, Error>
                    if let attempt {
                        attempt.mark(.prepared)
                        byteStream = ProviderAttemptMeasurements.Attempt.$opening.withValue(attempt) { transport.stream(httpRequest) }
                    } else if ProviderAttemptMeasurements.Attempt.opening != nil {
                        // A nested diagnostic wrapper may inherit its parent binding. An
                        // unmeasured/omitted child must never borrow that earlier HTTP lane.
                        byteStream = ProviderAttemptMeasurements.Attempt.$opening.withValue(nil) { transport.stream(httpRequest) }
                    } else {
                        byteStream = transport.stream(httpRequest)
                    }
                    var finishedExplicitly = false

                    streamLoop: for try await chunk in byteStream {
                        if Task.isCancelled {
                            throw LumiereError.cancelled
                        }

                        try budget.consumeChunk(bytes: chunk.count)
                        let sseEvents = try parser.feed(chunk, maximumEvents: budget.nextFeedMaximum)
                        try budget.consumeFrames(sseEvents.count)
                        for sseEvent in sseEvents {
                            if Task.isCancelled {
                                throw LumiereError.cancelled
                            }
                            state.sawDataEvent = true
                            let step = try processEvent(sseEvent, &state)
                            // Admit the complete control/text batch before yielding any of it.
                            // In particular a terminal tool-call bundle cannot lose its last event.
                            try budget.consumeOutputEvents(step.events.count)
                            for event in step.events {
                                try publish(event)
                            }
                            if step.isDone {
                                finishedExplicitly = true
                                break streamLoop
                            }
                        }
                    }

                    if !finishedExplicitly {
                        if Task.isCancelled {
                            throw LumiereError.cancelled
                        }
                        let trailingEvents = try parser.finish()
                        try budget.consumeFrames(trailingEvents.count)
                        for sseEvent in trailingEvents {
                            if Task.isCancelled {
                                throw LumiereError.cancelled
                            }
                            state.sawDataEvent = true
                            let step = try processEvent(sseEvent, &state)
                            // Admit the complete control/text batch before yielding any of it.
                            // In particular a terminal tool-call bundle cannot lose its last event.
                            try budget.consumeOutputEvents(step.events.count)
                            for event in step.events {
                                try publish(event)
                            }
                            if step.isDone {
                                finishedExplicitly = true
                                break
                            }
                        }
                    }

                    if !finishedExplicitly {
                        if Task.isCancelled {
                            throw LumiereError.cancelled
                        }
                        if !state.sawDataEvent {
                            throw LumiereError.decoding(
                                "\(providerName) response was not SSE (no data events received)"
                            )
                        }
                        if let requiredTerminator {
                            throw LumiereError.decoding(
                                "\(providerName) SSE stream ended before \(requiredTerminator)"
                            )
                        }
                        let finalEvents = finalize(&state)
                        try budget.consumeOutputEvents(finalEvents.count)
                        for event in finalEvents {
                            try publish(event)
                        }
                    }

                    attempt?.mark(.end(.finished))
                    continuation.finish()
                } catch let raw {
                    // A capacity/cut error is terminal, even before the first output.
                    // Do not hand it to provider-specific HTTP fallback/credential handlers.
                    if let cut = raw as? GenerationCutOff, !Task.isCancelled {
                        attempt?.mark(.end(.cut))
                        continuation.finish(throwing: cut)
                        return
                    }
                    let error = address.map { OpenCodeRefusal.explaining(raw, from: $0) } ?? raw
                    let mappedError: (any Error)? = Task.isCancelled ? nil : await httpErrorMapper?(error)
                    let finalError = mappedError ?? normalizeError(error, cancelled: Task.isCancelled, apiKey: apiKey)
                    if let attempt {
                        attempt.mark(.end((finalError as? LumiereError) == .cancelled ? .cancelled : .failed))
                    }
                    continuation.finish(throwing: finalError)
                }
            }

            continuation.onTermination = { reason in
                if case .cancelled = reason { attempt?.mark(.end(.cancelled)) }
                task.cancel()
            }
        }
    }

    /// What one provider's reasoning-effort default turned out to accept, remembered per model.
    ///
    /// `EffortLadder` asks for the lowest effort first; the first rung an API refuses (HTTP 400) is skipped from then
    /// on, so the extra round trip is paid once per model and not on every call.
    final class EffortMemory: @unchecked Sendable {
        private let lock = NSLock()
        private var firstRung: [String: Int] = [:]

        init() {}

        func start(for model: String) -> Int {
            lock.lock(); defer { lock.unlock() }
            return firstRung[model] ?? 0
        }

        func remember(_ rung: Int, for model: String) {
            lock.lock(); defer { lock.unlock() }
            firstRung[model] = max(firstRung[model] ?? 0, rung)
        }
    }

    /// Runs `stream` with each effort of `ladder` in turn (nil: send none) until one is not refused.
    ///
    /// An API that does not take the field, or not that value, answers HTTP 400 before any text; the same request is
    /// then sent once more with the next rung, so a default can never break a model that does not take it. A refusal
    /// after the first event, any other error and cancellation end the stream as they are. `ladder` should end with nil.
    static func withEffortFallback<Event: Sendable>(
        ladder: [String?],
        model: String,
        memory: EffortMemory,
        isRefusal: @escaping @Sendable (any Error) -> Bool = { error in
            if case LumiereError.http(400, _)? = error as? LumiereError { return true }
            return false
        },
        stream: @escaping @Sendable (String?) -> AsyncThrowingStream<Event, Error>
    ) -> AsyncThrowingStream<Event, Error> {
        // A newly created Task is unstructured and need not inherit its caller's
        // cancellation. A stopped turn must not open even its first provider request.
        if Task.isCancelled {
            return AsyncThrowingStream { $0.finish(throwing: LumiereError.cancelled) }
        }
        guard ladder.count > 1 else { return stream(ladder.first ?? nil) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                var rung = min(memory.start(for: model), ladder.count - 1)
                while true {
                    var yielded = false
                    do {
                        if Task.isCancelled { throw LumiereError.cancelled }
                        for try await event in stream(ladder[rung]) {
                            if Task.isCancelled { throw LumiereError.cancelled }
                            yielded = true
                            if case .terminated = continuation.yield(event) { throw LumiereError.cancelled }
                        }
                        if Task.isCancelled { throw LumiereError.cancelled }
                        memory.remember(rung, for: model)
                        continuation.finish()
                        return
                    } catch where !yielded && !Task.isCancelled && rung < ladder.count - 1
                        && !(error is GenerationCutOff) && isRefusal(error) {
                        rung += 1
                    } catch {
                        continuation.finish(throwing: error)
                        return
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Whether a text that stopped for `reason` is missing its end, in the words of every service spoken to here. Nil for no reason and
    /// for one none of them documents, as a gateway may send.
    static func wasCut(stoppedBy reason: String?) -> Bool? {
        guard let reason = reason?.lowercased() else { return nil }
        if ["stop", "end_turn", "stop_sequence", "tool_use", "tool_calls", "function_call", "completed"].contains(reason) { return false }
        // The room it had, which what a model thinks takes up too; then the ones that hold the rest of a text back.
        let cuts: Set<String> = ["length", "max_tokens", "max_output_tokens", "model_context_window_exceeded", "content_filter", "refusal", "safety",
                                 "recitation", "blocklist", "prohibited_content", "spii"]
        return cuts.contains(reason) ? true : nil
    }

    /// Mutable accounting state kept during one SSE generation stream.
    struct StreamState: Sendable {
        var model: String
        var inputTokens: Int?
        var outputTokens: Int?
        var startedAt: ContinuousClock.Instant
        var timeToFirstToken: Duration?
        var toolCalls = ToolCallAccumulator()
        var apiKey: Secret?
        var sawDataEvent = false
        /// The effort the request carried, copied into the usage so the log can say what was sent.
        var reasoningEffort: String?
        /// Prompt-cache hits the provider reported (see `GenerationUsage.cachedInputTokens`).
        var cachedInputTokens: Int?
        /// Why the provider says it stopped, the last time it said so (see `GenerationUsage.wasCut`).
        var stopReason: String?

        mutating func recordFirstTokenIfNeeded() {
            if timeToFirstToken == nil {
                timeToFirstToken = startedAt.duration(to: ContinuousClock.now)
            }
        }

        func makeUsage() -> GenerationUsage {
            GenerationUsage(
                model: model,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                timeToFirstToken: timeToFirstToken,
                total: startedAt.duration(to: ContinuousClock.now),
                reasoningEffort: reasoningEffort,
                cachedInputTokens: cachedInputTokens,
                wasCut: GeneratorSupport.wasCut(stoppedBy: stopReason)
            )
        }
    }

    /// Output of processing a single SSE event.
    struct StreamStep<Event: Sendable>: Sendable {
        var events: [Event]
        var isDone: Bool

        init(events: [Event] = [], isDone: Bool = false) {
            self.events = events
            self.isDone = isDone
        }
    }
}
