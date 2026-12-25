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
    private var currentEvent: String?
    private var currentData = Data()
    private var currentID: String?
    private var currentRetry: Int?

    public init(maxBufferBytes: Int = defaultMaxBufferBytes) {
        self.maxBufferBytes = max(1024, maxBufferBytes)
    }

    /// Feeds the next chunk of raw bytes and returns any completed SSE events.
    public mutating func feed(_ chunk: Data) throws -> [SSEEvent] {
        var events: [SSEEvent] = []
        var index = chunk.startIndex

        while index < chunk.endIndex {
            let byte = chunk[index]
            index = chunk.index(after: index)

            if pendingCR {
                pendingCR = false
                if byte == 0x0A { // \n completing a \r\n pair split across chunks
                    continue
                }
            }

            if byte == 0x0D { // \r
                pendingCR = true
                if let event = try processLineBuffer() {
                    events.append(event)
                }
                continue
            }

            if byte == 0x0A { // \n
                if let event = try processLineBuffer() {
                    events.append(event)
                }
                continue
            }

            lineBuffer.append(byte)
            if lineBuffer.count > maxBufferBytes {
                throw LumiereError.decoding("SSE line exceeded maximum buffer size (\(maxBufferBytes) bytes)")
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
        let rawLine = lineBuffer
        lineBuffer.removeAll(keepingCapacity: true)

        if rawLine.isEmpty {
            return dispatchEvent()
        }

        guard let line = String(data: rawLine, encoding: .utf8) else {
            throw LumiereError.decoding("SSE line contained invalid UTF-8 bytes")
        }

        // Comment line.
        if line.hasPrefix(":") {
            return nil
        }

        let field: Substring
        var value: Substring
        if let colonIndex = line.firstIndex(of: ":") {
            field = line[..<colonIndex]
            let afterColon = line.index(after: colonIndex)
            value = line[afterColon...]
            if value.hasPrefix(" ") {
                value = value.dropFirst()
            }
        } else {
            field = line[...]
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
            guard fieldBytes < maxBufferBytes - currentData.count else {
                throw LumiereError.decoding("SSE event exceeded maximum buffer size (\(maxBufferBytes) bytes)")
            }
            currentData.append(contentsOf: value.utf8)
            currentData.append(0x0A)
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
            currentData.removeAll(keepingCapacity: true)
            currentRetry = nil
        }

        // Per SSE spec, dispatch only if at least one data field was received
        // (even if empty, e.g. `data:`).
        guard !currentData.isEmpty else {
            return nil
        }

        return SSEEvent(
            event: currentEvent,
            data: String(decoding: currentData.dropLast(), as: UTF8.self),
            id: currentID,
            retry: currentRetry
        )
    }
}
