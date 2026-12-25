import Foundation
import Testing
@testable import LumiereProviders
import LumiereCore

@Suite("SSEParser")
struct SSEParserTests {
    @Test func parsesEventsFieldsCommentsAndMultilineData() throws {
        let raw = """
        : keep-alive comment
        id: 42
        event: message
        retry: 1500
        data: first line
        data:  second line with leading space

        data: no event name

        """

        var parser = SSEParser()
        var events = try parser.feed(Data(raw.utf8))
        events.append(contentsOf: try parser.finish())

        #expect(events.count == 2)
        #expect(events[0] == SSEEvent(event: "message", data: "first line\n second line with leading space", id: "42", retry: 1500))
        #expect(events[1] == SSEEvent(event: nil, data: "no event name", id: "42", retry: nil))
    }

    @Test func handlesOneByteChunksIncludingSplitUTF8AndCRLF() throws {
        let raw = "event: delta\r\ndata: olá ação 🚀\r\n\r\ndata: [DONE]\r\n\r\n"
        let bytes = Array(raw.utf8)

        var parser = SSEParser()
        var events: [SSEEvent] = []
        for byte in bytes {
            events.append(contentsOf: try parser.feed(Data([byte])))
        }
        events.append(contentsOf: try parser.finish())

        #expect(events == [
            SSEEvent(event: "delta", data: "olá ação 🚀"),
            SSEEvent(event: nil, data: "[DONE]"),
        ])
    }

    @Test func handlesStandaloneCRLineEndings() throws {
        var parser = SSEParser()
        var events = try parser.feed(Data("data: um\rdata: dois\r\r".utf8))
        events.append(contentsOf: try parser.finish())

        #expect(events == [SSEEvent(data: "um\ndois")])
    }

    @Test func flushesTrailingEventWithoutFinalBlankLine() throws {
        var parser = SSEParser()
        var events = try parser.feed(Data("event: done\ndata: ok".utf8))
        #expect(events.isEmpty)

        events.append(contentsOf: try parser.finish())
        #expect(events == [SSEEvent(event: "done", data: "ok")])
    }

    @Test func emptyDataLinesCannotEvadeTheEventByteLimit() throws {
        var parser = SSEParser(maxBufferBytes: 1024)
        for _ in 0..<1024 {
            #expect(try parser.feed(Data("data:\n".utf8)).isEmpty)
        }
        #expect(throws: LumiereError.self) {
            _ = try parser.feed(Data("data:\n".utf8))
        }
    }

    @Test func countsUTF8AndSeparatorsInTheEventLimitAndResetsAfterDispatch() throws {
        let field = Data("data: é\r\n".utf8) // two payload bytes and one LF
        var parser = SSEParser(maxBufferBytes: 1024)
        for _ in 0..<341 {
            #expect(try parser.feed(field).isEmpty)
        }
        #expect(try parser.feed(Data("data:\r\n".utf8)).isEmpty) // exactly 1,024 buffered bytes
        let first = try parser.feed(Data("\r\n".utf8))
        #expect(first.count == 1)
        #expect(first.first?.data.utf8.count == 1023)
        #expect(first.first?.data == String(repeating: "é\n", count: 341))
        #expect(try parser.feed(Data("data: [DONE]\n\n".utf8)) == [SSEEvent(data: "[DONE]")])

        for _ in 0..<341 {
            #expect(try parser.feed(field).isEmpty)
        }
        #expect(throws: LumiereError.self) {
            _ = try parser.feed(Data("data: a\n".utf8)) // 1,023 + 2 over limit
        }
    }

    @Test func preservesEmptyDataEventAndIgnoresCommentOnlyEvents() throws {
        var parser = SSEParser(maxBufferBytes: 1024)
        #expect(try parser.feed(Data(": comment\n\n".utf8)).isEmpty)
        #expect(try parser.feed(Data("data:\n\n".utf8)) == [SSEEvent(data: "")])
        #expect(try parser.feed(Data("data: um\ndata:\ndata: dois\n\n".utf8)) == [SSEEvent(data: "um\n\ndois")])
    }

    @Test func throwsWhenBufferExceedsLimit() {
        var parser = SSEParser(maxBufferBytes: 1024)
        let oversized = Data(repeating: UInt8(ascii: "a"), count: 1025)

        do {
            _ = try parser.feed(oversized)
            Issue.record("Expected decoding error for oversized SSE line")
        } catch let error as LumiereError {
            guard case .decoding = error else {
                Issue.record("Expected .decoding error, got \(error)")
                return
            }
        } catch {
            Issue.record("Expected LumiereError, got \(error)")
        }
    }

    @Test func throwsOnInvalidUTF8Bytes() {
        var parser = SSEParser()
        let invalidUTF8 = Data([0x64, 0x61, 0x74, 0x61, 0x3A, 0x20, 0xFF, 0xFE, 0x0A])

        do {
            _ = try parser.feed(invalidUTF8)
            Issue.record("Expected decoding error for invalid UTF-8")
        } catch let error as LumiereError {
            guard case .decoding = error else {
                Issue.record("Expected .decoding error, got \(error)")
                return
            }
        } catch {
            Issue.record("Expected LumiereError, got \(error)")
        }
    }
}
