/// A cancelled caller must not join an uncooperative native decoder.
/// Only the first result is consumed. Late results cannot reach the turn.
package enum SpeechDeadline {
    package static func run<T: Sendable>(_ duration: Duration,
        operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let pipe = AsyncThrowingStream<T, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let worker = Task {
            do {
                try Task.checkCancellation()
                pipe.continuation.yield(try await operation())
                pipe.continuation.finish()
            } catch { pipe.continuation.finish(throwing: error) }
        }
        let timer = Task {
            try await Task.sleep(for: duration)
            pipe.continuation.finish(throwing: LumiereError.providerUnavailable("voice-timeout"))
        }
        defer {
            timer.cancel()
            worker.cancel()
            pipe.continuation.finish()
        }
        var results = pipe.stream.makeAsyncIterator()
        guard let value = try await results.next() else { throw CancellationError() }
        try Task.checkCancellation()
        return value
    }
}
