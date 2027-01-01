import Foundation
import Testing
import LumiereCore
@testable import LumiereProviders
import LumiereTestSupport

@Suite("Exact stream-level BOM and Unicode field boundaries")
struct SSEFramingUnicodeTests {
    @Test func streamBOMAndASCIIFieldsAreScalarAccurateAcrossAllTransportSplits() throws {
        let bom = "\u{FEFF}", mark = "\u{301}"
        for n in ["\n", "\r", "\r\n"] {
            let suites: [(String, [String])] = [
                ("\(bom)data: olá\(n)\(n)", ["olá"]),
                ("\(bom)\(bom)data: ignored\(n)\(n)data: mundo\(n)\(n)", ["mundo"]),
                ("\(n)\(bom)data: ignored\(n)\(n)", []),
                (": comment\(n)\(bom)data: ignored\(n)data: 日本語\(n)\(n)", ["日本語"]),
                ("data: A\(n)\(bom)data: ignored\(n)data: B\(n)\(n)", ["A\nB"]),
                ("data:\(mark)olá\(n)\(n)", ["\(mark)olá"]),
                ("data: \(mark)中文\(n)\(n)", ["\(mark)中文"]),
                ("data:  \(mark)x\(n)\(n)", [" \(mark)x"]),
                ("data:\(bom)valid\(n)\(n)", ["\(bom)valid"]),
                ("\(bom): ignored\(n)data: final", ["final"]),
            ]
            for (wire, expected) in suites {
                let bytes = Data(wire.utf8)
                for split in 0...bytes.count {
                    var parser = SSEParser()
                    let events = try parser.feed(Data(bytes.prefix(split)))
                        + parser.feed(Data(bytes.dropFirst(split))) + parser.finish()
                    #expect(events.map { Array($0.data.utf8) } == expected.map { Array($0.utf8) })
                }
            }
        }
    }

    @Test func firstLineBOMStillCostsWireBytesAndMalformedBytesRemainInvalid() throws {
        let bom = Array("\u{FEFF}".utf8)
        let atLimit = Data(bom + Array("data: ".utf8) + Array(repeating: UInt8(65), count: 1015))
        var ok = SSEParser(maxBufferBytes: 1024)
        #expect(try (ok.feed(atLimit + Data([10, 10]))).first?.data.utf8.count == 1015)
        var tooLong = SSEParser(maxBufferBytes: 1024)
        #expect(throws: LumiereError.self) { _ = try tooLong.feed(atLimit + Data([65, 10])) }
        // The entire coalesced callback still fails at a malformed physical line.
        let broken = Data(bom + Array("data: text\n\n".utf8) + [0xEF, 0xBB, 0x0A])
        var malformed = SSEParser()
        #expect(throws: LumiereError.self) { _ = try malformed.feed(broken) }
    }

    @Test func firstHeaderBOMYieldsTextButNonInitialBOMIsNotATerminalField() async throws {
        let bom = "\u{FEFF}"
        let delta = #"data: {"choices":[{"index":0,"delta":{"content":"Olá"}}]}"#
        let one = ScriptedSSEHTTPTransport(steps: [.text("\(bom)\(delta)\n\ndata: [DONE]\n\n")])
        let two = ScriptedSSEHTTPTransport(steps: [.text("\(delta)\n\n\(bom)data: [DONE]\n\n")])
        for (transport, success) in [(one, true), (two, false)] {
            let model = OpenAICompatibleGenerator(configuration: .ollama(model: "synthetic"), transport: transport)
            var seen = [String](), finished = false, declined = false
            do {
                for try await e in model.generate(.init(messages: [.init(role: .user, content: [.text("fixture")])])) {
                    switch e { case let .textDelta(s): seen.append(s); case .finished: finished = true }
                }
            } catch let reason as LumiereError {
                if case .decoding = reason { declined = true } else { throw reason }
            }
            #expect(seen == ["Olá"] && finished == success && declined == !success)
            #expect(transport.recordedRequests().count == 1)
        }
    }
}
