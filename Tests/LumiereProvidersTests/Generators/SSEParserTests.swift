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

    @Test func coalescedFramesMatchAllSplitPointsWithoutWaitingForEOF() throws {
        let wire = Data("id: id\r\nevent: text\r\ndata: 中文 é 🙂\r\n\r\ndata: uno\rdata: dos\r\rdata: [DONE]\n\n".utf8)
        let expected = [
            SSEEvent(event: "text", data: "中文 é 🙂", id: "id"),
            SSEEvent(data: "uno\ndos", id: "id"),
            SSEEvent(data: "[DONE]", id: "id")
        ]
        for split in 0...wire.count {
            var parser = SSEParser()
            var events = try parser.feed(wire.prefix(split))
            events += try parser.feed(wire.dropFirst(split))
            #expect(events == expected)
            #expect(try parser.finish().isEmpty)
        }
    }

    @Test func dataPayloadUTF8IsExactAcrossAllSplitPoints() throws {
        // Canonically equivalent strings can compare equal but have distinct UTF-8;
        // provider JSON/tool arguments must preserve the exact validated bytes.
        let first = "e\u{301}|é|가|가|❤️|🙂\u{200D}🙂"
        let second = "a\u{301}𐐷"
        let id = "id-e\u{301}"
        let event = "event-e\u{301}"
        let wire = Data("id: \(id)\r\nevent: \(event)\nretry: 42\rdata: \(first)\r\ndata:\ndata: \(second)\r\ndata:\r\n\r\ndata: [DONE]".utf8)
        let expected = [first + "\n\n" + second + "\n", "[DONE]"]
        for split in 0...wire.count {
            var parser = SSEParser()
            var events = try parser.feed(wire.prefix(split))
            events += try parser.feed(wire.dropFirst(split))
            events += try parser.finish()
            #expect(events.count == expected.count)
            guard events.count == expected.count else { continue }
            for (event, text) in zip(events, expected) {
                #expect(Array(event.data.utf8) == Array(text.utf8))
                #expect(event.id.map { Array($0.utf8) } == Array(id.utf8))
            }
            #expect(events.first?.event.map { Array($0.utf8) } == Array(event.utf8))
            #expect(events.first?.retry == 42)
            #expect(events.last?.event == nil)
            #expect(events.last?.retry == nil)
        }
    }

    @Test func copiedParserRetainsIndependentDataAndBudget() throws {
        var first = SSEParser(maxBufferBytes: 1024)
        let part = String(repeating: "e\u{301}", count: 170)
        #expect(try first.feed(Data("data: \(part)\n".utf8)).isEmpty)
        #expect(try first.feed(Data("data: \(part)\n".utf8)).isEmpty) // 1022 bytes including separators
        var second = first
        #expect(try first.feed(Data("data: a\n".utf8)).isEmpty)
        var over = second
        #expect(throws: LumiereError.self) { _ = try over.feed(Data("data: é\n".utf8)) }
        #expect(try second.feed(Data("data: b\n".utf8)).isEmpty)
        let one = try first.feed(Data("\n".utf8))
        let two = try second.feed(Data("\n".utf8))
        #expect(one.first?.data.utf8.count == 1023)
        #expect(two.first?.data.utf8.count == 1023)
        #expect(one.first.map { Array($0.data.utf8) } == Array((part + "\n" + part + "\na").utf8))
        #expect(two.first.map { Array($0.data.utf8) } == Array((part + "\n" + part + "\nb").utf8))
        #expect(try first.feed(Data("data:\n\n".utf8)) == [SSEEvent(data: "")])
    }

    @Test func cancellationCheckpointsAreNotWireDelimiters() throws {
        let q = 16 * 1024
        for offset in [-1, 0, 1] {
            let payload = String(repeating: "x", count: q + offset - 6)
            let first = Data("data: \(payload)\r".utf8)
            var one = SSEParser(), split = SSEParser()
            let tail = Data("\n\r\ndata: fin\n\n".utf8)
            let expected = [SSEEvent(data: payload), SSEEvent(data: "fin")]
            #expect(try one.feed(first + tail) == expected)
            #expect(try split.feed(first).isEmpty)
            #expect(try split.feed(tail) == expected)
        }
        // Unaligned Unicode and a line spanning several checkpoints.
        let long = String(repeating: "é🙂", count: q)
        var parser = SSEParser()
        #expect(try parser.feed(Data("data: \(long)\n\n".utf8)) == [SSEEvent(data: long)])
    }

    @Test func refusesMalformedTailWithoutReturningEarlierFrameFromSameFeed() {
        var parser = SSEParser()
        var bytes = Data("data: [DONE]\n\ndata: ".utf8)
        bytes.append(contentsOf: [0xff, 0x0a])
        #expect(throws: LumiereError.self) { _ = try parser.feed(bytes) }
    }

    @Test func cancelledFeedStopsBeforeReturningBufferedEvents() async {
        let refused = await Task {
            var parser = SSEParser()
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try parser.feed(Data("data: should not be delivered\n\n".utf8))
                return false
            } catch is CancellationError { return true }
            catch { return false }
        }.value
        #expect(refused)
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
