import Foundation

/// Strict, bounded framing for the fixed-length HTTP/1.1 requests made by the two socket fixtures.
/// Nothing from a request (including the body) is included in diagnostic counters.
public enum LoopbackFixtureWire {
    public static let limit = 65_536
    public enum Frame: Equatable {
        case more, invalid, complete(String)
    }

    /// Return the header only, and only after every declared body byte has arrived.
    /// No scripted endpoint accepts chunked uploads, pipelining, or ambiguous framing.
    public static func frame(_ bytes: Data) -> Frame {
        guard bytes.count <= limit else { return .invalid }
        guard let separator = bytes.range(of: Data("\r\n\r\n".utf8)) else {
            return bytes.count == limit ? .invalid : .more
        }
        guard let header = String(data: bytes[..<separator.lowerBound], encoding: .utf8) else { return .invalid }
        var bodyLength: Int?
        for line in header.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            let name = line[..<colon].lowercased()
            if name == "transfer-encoding" { return .invalid }
            if name == "content-length" {
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                guard bodyLength == nil, !value.isEmpty,
                      value.utf8.allSatisfy({ (48...57).contains($0) }), let length = Int(value),
                      length <= limit - bytes.distance(from: bytes.startIndex, to: separator.upperBound) else { return .invalid }
                bodyLength = length
            }
        }
        let expected = bodyLength ?? 0
        let actual = bytes.distance(from: separator.upperBound, to: bytes.endIndex)
        if actual < expected { return .more }
        return actual == expected ? .complete(header) : .invalid
    }

    /// A peer disappearing from the pending accept queue is not a broken listening socket.
    /// WSAEINTR / WSAEWOULDBLOCK / WSAECONNABORTED / WSAECONNRESET.
    public static func retryWindowsAccept(_ code: Int32) -> Bool {
        [10004, 10035, 10053, 10054].contains(code)
    }
}

/// Counts, native numeric codes only. No URLs, request headers, request bodies or credentials.
public struct LoopbackFixtureCounters: Sendable, CustomStringConvertible {
    public var accepted = 0
    public var framed = 0
    public var replies = 0
    public var readFailures = 0
    public var writeFailures = 0
    public var acceptFailures = 0
    public var lastAcceptCode: Int32?
    public init() {}

    public var description: String {
        "fixture accepted=\(accepted) framed=\(framed) replies=\(replies) readFailures=\(readFailures) writeFailures=\(writeFailures) acceptFailures=\(acceptFailures) lastAcceptCode=\(lastAcceptCode.map(String.init) ?? "none")"
    }
}
