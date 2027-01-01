import Foundation
import LumiereCore

/// One parsed Server-Sent Events frame.
public struct SSEEvent: Hashable, Sendable {
    public var event: String?
    public var data: String
    public var id: String?
    public var retry: Int?

    public init(event: String? = nil, data: String, id: String? = nil, retry: Int? = nil) {
        self.event = event
        self.data = data
        self.id = id
        self.retry = retry
    }
}

/// Incremental, byte-accurate parser for Server-Sent Events (`text/event-stream`).
///
/// Buffers raw bytes until a line terminator (`\r\n`, `\n`, or standalone `\r`) is seen so
/// multi-byte UTF-8 sequences and CRLF pairs split across transport chunks are decoded intact.
public struct SSEParser: Sendable {
    /// Default maximum buffered bytes for a single incomplete line or event.
    public static let defaultMaxBufferBytes = 8 * 1024 * 1024

    private let maxBufferBytes: Int
    private var lineBuffer = Data()
    private var pendingCR = false
    private var atStreamStart = true
    private var currentEvent: String?
    // Every physical line has already passed strict UTF-8 validation. Keep the
    // payload as text instead of encoding each field to Data and decoding it
    // again when the event is dispatched. Nil distinguishes no field from an
    // explicitly empty data field. Bytes include the protocol's final LF.
    private var currentData: String?
    private var currentDataBytes = 0
    private var currentID: String?
    private var currentRetry: Int?

    public init(maxBufferBytes: Int = defaultMaxBufferBytes) {
        self.maxBufferBytes = max(1024, maxBufferBytes)
    }

    /// Feeds the next chunk of raw bytes and returns any completed SSE events.
    public mutating func feed(_ chunk: Data) throws -> [SSEEvent] {
        try feed(chunk, maximumEvents: ResponseStreamingLimits.standard.framesPerFeed)
    }

    /// The generator supplies the smaller of the remaining response-frame budget
    /// and the per-callback bound. Reject the entire feed rather than return a
    /// partial batch containing a completed tool call or terminal event.
    mutating func feed(_ chunk: Data, maximumEvents: Int) throws -> [SSEEvent] {
        var events: [SSEEvent] = []
        // Keep the existing chunk-level validation boundary: a malformed line must not make
        // earlier bytes from the same feed look like a validated terminal/tool event.
        // Scan contiguous bytes instead of performing one mutating Data.append per UTF-8 byte.
        // Never decode a split scalar until its entire physical line has arrived.
        try chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let base = bytes.baseAddress else { return }
            var index = 0
            let scanQuantum = 16 * 1024
            var checkpoint = 0
            while index < bytes.count {
                if index >= checkpoint {
                    try Task.checkCancellation()
                    checkpoint = index + min(scanQuantum, bytes.count - index)
                }
                if pendingCR {
                    pendingCR = false
                    if bytes[index] == 0x0A {
                        index += 1
                        continue
                    }
                }
                let start = index
                while index < checkpoint, bytes[index] != 0x0D, bytes[index] != 0x0A {
                    index += 1
                }
                let n = index - start
                guard n <= maxBufferBytes - lineBuffer.count else {
                    throw LumiereError.decoding("SSE line exceeded maximum buffer size (\(maxBufferBytes) bytes)")
                }
                if index < bytes.count, bytes[index] == 0x0D || bytes[index] == 0x0A {
                    // When a whole line is already in this callback, decode it directly. No
                    // intermediate per-line Data and no copy to an accumulating line buffer.
                    let event: SSEEvent?
                    if lineBuffer.isEmpty {
                        if n == 0 {
                            atStreamStart = false
                            event = dispatchEvent()
                        } else {
                            guard let line = String(bytes: bytes[start..<index], encoding: .utf8) else {
                                throw LumiereError.decoding("SSE line contained invalid UTF-8 bytes")
                            }
                            event = try processLine(Self.preservingLeadingBOM(line, from: bytes[start..<index]))
                        }
                    } else {
                        if n > 0 { lineBuffer.append(base.advanced(by: start), count: n) }
                        event = try processLineBuffer()
                    }
                    if let event {
                        guard events.count < maximumEvents else { throw ResponseStreamingBudget.exceeded }
                        events.append(event)
                    }
                    pendingCR = bytes[index] == 0x0D
                    index += 1
                } else if n > 0 {
                    lineBuffer.append(base.advanced(by: start), count: n)
                }
            }
        }
        return events
    }

    /// Flushes any trailing line or incomplete event at EOF.
    public mutating func finish() throws -> [SSEEvent] {
        pendingCR = false
        var events: [SSEEvent] = []

        if !lineBuffer.isEmpty {
            if let event = try processLineBuffer() {
                events.append(event)
            }
        }
        if let event = dispatchEvent() {
            events.append(event)
        }
        return events
    }

    private mutating func processLineBuffer() throws -> SSEEvent? {
        guard !lineBuffer.isEmpty else { return dispatchEvent() }
        // Decode before clearing. Aliasing the accumulated Data while clearing it
        // with kept capacity would make an unnecessary copy for fragmented lines.
        guard let line = String(data: lineBuffer, encoding: .utf8) else {
            throw LumiereError.decoding("SSE line contained invalid UTF-8 bytes")
        }
        let exact = Self.preservingLeadingBOM(line, from: lineBuffer)
        lineBuffer.removeAll(keepingCapacity: true)
        return try processLine(exact)
    }

    /// Foundation's per-buffer UTF-8 conversion may swallow a leading BOM on each
    /// physical line. Only that rare prefix needs reconstruction, after validation.
    /// The common path keeps the existing Foundation decoder even on macOS 14.
    private static func preservingLeadingBOM<Bytes: Collection>(_ validated: String, from bytes: Bytes) -> String
        where Bytes.Element == UInt8 {
        if bytes.first == 0xEF, bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: bytes, as: UTF8.self)
        }
        return validated
    }

    private mutating func processLine(_ physicalLine: String) throws -> SSEEvent? {
        // SSE strips exactly one BOM for the entire UTF-8 stream, not one per
        // physical line. A complete line has already passed strict validation.
        let bytes = physicalLine.utf8
        var start = bytes.startIndex
        if atStreamStart {
            atStreamStart = false
            if physicalLine.unicodeScalars.first?.value == 0xFEFF { start = bytes.index(start, offsetBy: 3) }
        }
        let end = bytes.endIndex
        guard start != end else { return dispatchEvent() }
        if bytes[start] == 0x3A { return nil }

        // ASCII delimiter bytes are necessarily Unicode scalar boundaries.
        // Never consume a combining mark attached to ':' or the optional space.
        let field: Substring
        let value: Substring
        if let colon = bytes[start...].firstIndex(of: 0x3A) {
            field = physicalLine[start..<colon]
            var next = bytes.index(after: colon)
            if next != end, bytes[next] == 0x20 { bytes.formIndex(after: &next) }
            value = physicalLine[next...]
        } else {
            field = physicalLine[start...]
            value = ""
        }

        switch field {
        case "event":
            currentEvent = String(value)
        case "data":
            // SSE appends one LF for every data field, even an empty one.
            // Count it before allocation; neither the number of fields nor
            // their separators may evade the byte limit.
            let fieldBytes = value.utf8.count
            guard fieldBytes < maxBufferBytes - currentDataBytes else {
                throw LumiereError.decoding("SSE event exceeded maximum buffer size (\(maxBufferBytes) bytes)")
            }
            currentDataBytes += fieldBytes + 1
            // Store the separator *between* fields so dispatch does not need
            // to remove a Character (which may contain joined Unicode scalars).
            if currentData == nil {
                currentData = String(value)
            } else {
                currentData?.append("\n")
                currentData?.append(contentsOf: value)
            }
        case "id":
            if !value.contains("\u{0000}") {
                currentID = String(value)
            }
        case "retry":
            if !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }), let ms = Int(value) {
                currentRetry = ms
            }
        default:
            // Unknown fields are ignored per the SSE specification.
            break
        }

        return nil
    }

    private mutating func dispatchEvent() -> SSEEvent? {
        defer {
            currentEvent = nil
            currentData = nil
            currentDataBytes = 0
            currentRetry = nil
        }

        // Per SSE spec, dispatch only if at least one data field was received
        // (even if empty, e.g. `data:`).
        guard let data = currentData else {
            return nil
        }

        return SSEEvent(
            event: currentEvent,
            data: data,
            id: currentID,
            retry: currentRetry
        )
    }
}
