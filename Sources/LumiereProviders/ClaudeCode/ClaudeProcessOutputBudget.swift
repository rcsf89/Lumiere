import Foundation

/// Claude Code speaks newline-delimited JSON over a child process pipe, not SSE.
/// Each handle belongs to exactly one request, including its initial/warm output.
/// Bound all raw bytes, callbacks, lines and a single JSON record before copying
/// bytes into an incomplete line or publishing a batch to the unbounded stream.
struct ClaudeProcessOutputLimits: Sendable {
    let wireBytes: Int
    let callbacks: Int
    let lines: Int
    let lineBytes: Int

    init(wireBytes: Int = 64 * 1024 * 1024, callbacks: Int = 65_536,
         lines: Int = 65_536, lineBytes: Int = 8 * 1024 * 1024) {
        let valid = wireBytes > 0 && callbacks > 0 && lines > 0 && lineBytes > 0
        self.wireBytes = valid ? wireBytes : 0
        self.callbacks = valid ? callbacks : 0
        self.lines = valid ? lines : 0
        self.lineBytes = valid ? lineBytes : 0
    }

    static let standard = Self()
    static var exceeded: GenerationCutOff { GenerationCutOff(cause: .responseCapacityExceeded) }
}

/// Chunk admission is atomic with respect to the returned line batch. On a
/// failed callback, no line (even a preceding result record in that callback)
/// escapes, and an incomplete record is never decoded or emitted at EOF.
struct ClaudeProcessOutputFramer: Sendable {
    private var pending = Data()
    private var bytesRemaining: Int
    private var callbacksRemaining: Int
    private var linesRemaining: Int
    private let maxLineBytes: Int
    private var failed = false
    private var finished = false

    init(limits: ClaudeProcessOutputLimits = .standard) {
        bytesRemaining = limits.wireBytes
        callbacksRemaining = limits.callbacks
        linesRemaining = limits.lines
        maxLineBytes = limits.lineBytes
    }

    mutating func feed(_ chunk: Data) throws -> [String] {
        do {
            guard !failed, !finished, callbacksRemaining > 0,
                  chunk.count <= bytesRemaining else { throw ClaudeProcessOutputLimits.exceeded }
            callbacksRemaining -= 1
            bytesRemaining -= chunk.count
            var lines: [String] = []
            var start = chunk.startIndex
            // Scan only this callback, never the incomplete prefix accumulated
            // earlier. Contiguous complete records need no pending-buffer copy.
            while start < chunk.endIndex {
                let newline = chunk[start...].firstIndex(of: 0x0A)
                let end = newline ?? chunk.endIndex
                let length = end - start
                guard pending.count <= maxLineBytes, length <= maxLineBytes - pending.count else {
                    throw ClaudeProcessOutputLimits.exceeded
                }
                if let newline {
                    guard linesRemaining > 0 else { throw ClaudeProcessOutputLimits.exceeded }
                    linesRemaining -= 1
                    if pending.isEmpty {
                        lines.append(String(decoding: chunk[start..<end], as: UTF8.self))
                    } else {
                        pending.append(contentsOf: chunk[start..<end])
                        lines.append(String(decoding: pending, as: UTF8.self))
                        pending.removeAll(keepingCapacity: true)
                    }
                    start = chunk.index(after: newline)
                } else {
                    pending.append(contentsOf: chunk[start..<end])
                    start = end
                }
            }
            return lines
        } catch {
            fail()
            throw error
        }
    }

    /// The historical protocol admits one last complete JSON record at EOF
    /// even if there is no trailing newline, subject to the same line budget.
    mutating func finish() throws -> [String] {
        guard !failed, !finished else { throw ClaudeProcessOutputLimits.exceeded }
        finished = true
        guard !pending.isEmpty else { return [] }
        guard linesRemaining > 0 else {
            fail()
            throw ClaudeProcessOutputLimits.exceeded
        }
        linesRemaining -= 1
        let line = String(decoding: pending, as: UTF8.self)
        pending.removeAll()
        return [line]
    }

    private mutating func fail() {
        failed = true
        pending.removeAll()
    }
}

/// Defense in depth for injected/process-wrapper implementations, applied prior
/// to decoding a JSON record. The real pipe also counts newline bytes; this
/// counts the already-decoded line bytes and each accepted line/event.
struct ClaudeProcessLineBudget: Sendable {
    private var bytesRemaining: Int
    private var linesRemaining: Int
    private let maximumLineBytes: Int

    init(limits: ClaudeProcessOutputLimits = .standard) {
        bytesRemaining = limits.wireBytes
        linesRemaining = limits.lines
        maximumLineBytes = limits.lineBytes
    }

    mutating func consume(_ line: String) throws {
        let bytes = line.utf8.count
        guard bytes <= maximumLineBytes, bytes <= bytesRemaining, linesRemaining > 0 else {
            throw ClaudeProcessOutputLimits.exceeded
        }
        bytesRemaining -= bytes
        linesRemaining -= 1
    }
}
