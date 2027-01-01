import Foundation
import Testing
import LumiereCore
@testable import LumiereProviders
import LumiereTestSupport

@Suite("Single-choice Chat Completions stream", .timeLimit(.minutes(1)))
struct SingleChoiceCoherenceTests {
    private struct Result {
        var text: [String] = []
        var finished = false
        var tokens: Int?
        var extra = 0
        var cut: GenerationCutOff?
        var requests = 0
    }

    private func collect(_ payloads: [String], rich: Bool) async throws -> Result {
        // The extra efforts are deliberately enabled: a protocol failure must not climb the ladder.
        let transport = ScriptedSSEHTTPTransport(steps: payloads.map { .text("data: \($0)\n\n") })
        var config = OpenAICompatibleGenerator.Configuration.ollama(model: "synthetic")
        config.reasoningEffort = "high"
        let model = OpenAICompatibleGenerator(configuration: config, transport: transport)
        let request = GenerationRequest(messages: [.init(role: .user, content: [.text("cor")])])
        var result = Result()
        do {
            if rich {
                for try await e in model.generateRich(.init(base: request)) {
                    switch e {
                    case let .textDelta(s): result.text.append(s)
                    case let .finished(u): result.finished = true; result.tokens = u.outputTokens
                    case .toolCallDelta, .toolCallCompleted: result.extra += 1
                    }
                }
            } else {
                for try await e in model.generate(request) {
                    switch e {
                    case let .textDelta(s): result.text.append(s)
                    case let .finished(u): result.finished = true; result.tokens = u.outputTokens
                    }
                }
            }
        } catch let cut as GenerationCutOff {
            result.cut = cut
        }
        result.requests = transport.recordedRequests().count
        return result
    }

    private let start = #"{"choices":[{"index":0,"delta":{"content":"base"}}]}"#
    private func assertCuts(_ payload: String, rich: Bool, prior: Bool) async throws {
        let r = try await collect((prior ? [start] : []) + [payload, "[DONE]"], rich: rich)
        #expect(r.text == (prior ? ["base"] : []))
        #expect(!r.finished && r.extra == 0 && r.requests == 1)
        #expect(r.cut?.precludesAutomaticRetry == true)
        #expect(r.cut?.cause == .ambiguousChoice)
    }

    @Test func multiChoiceBatchNeverEmitsAnyOfItsItemsOrFinishes() async throws {
        for rich in [false, true] {
            for prior in [false, true] {
                for second in [0, 1] {
                    let wire = #"{"choices":[{"index":0,"delta":{"content":"azul"}},{"index":\#(second),"delta":{"content":"verde"},"finish_reason":"stop"}]}"#
                    try await assertCuts(wire, rich: rich, prior: prior)
                }
            }
        }
    }

    @Test func nonzeroOrMalformedExplicitIndexNeverBecomesZero() async throws {
        for rich in [false, true] {
            for index in ["1", "-1", "0.5", #""0""#, "false", "true", "null", "{}"] {
                let wire = #"{"choices":[{"index":\#(index),"delta":{"content":"outra"}}]}"#
                try await assertCuts(wire, rich: rich, prior: true)
            }
        }
    }

    @Test func suppliedChoicesMustBeAnArrayOfChoiceObjects() async throws {
        for rich in [false, true] {
            for invalid in [#"{"choices":"ignored"}"#, #"{"choices":[null]}"#, #"{"choices":null}"#,
                            #"{"choices":[0]}"#, #"{"choices":{"delta":{"content":"verde"}}}"#] {
                try await assertCuts(invalid, rich: rich, prior: true)
            }
        }
    }

    @Test func singletonIndexZeroOrAbsentAndUsageOnlyFrameRemainCompatible() async throws {
        for rich in [false, true] {
            for index in [#""index":0,"#, #""index":0.0,"#, ""] {
                let frame = #"{"choices":[{\#(index)"delta":{"content":"azul"}}]}"#
                let result = try await collect([
                    frame, #"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#,
                    #"{"choices":[],"usage":{"prompt_tokens":2,"completion_tokens":1}}"#, "[DONE]",
                ], rich: rich)
                #expect(result.text == ["azul"] && result.finished && result.extra == 0)
                #expect(result.tokens == 1 && result.cut == nil && result.requests == 1)
            }
        }
    }

    @Test func metadataIsANoopNotAChoiceOrTerminal() async throws {
        for rich in [false, true] {
            for metadata in [#"{"choices":[]}"#, #"{"choices":[],"usage":null}"#,
                             #"{"choices":[],"usage":null,"prompt_annotations":[{"prompt_index":0}]}"#,
                             #"{"choices":[],"prompt_filter_results":[{"prompt_index":0}]}"#,
                             #"{"choices":[],"unused":{"content":"not a delta","finish_reason":"stop"}}"#] {
                let r = try await collect([metadata, start, "[DONE]"], rich: rich)
                #expect(r.text == ["base"] && r.finished && r.cut == nil && r.requests == 1)
                do {
                    _ = try await collect([metadata], rich: rich)
                    Issue.record("Metadata without a transport terminator became a finished answer")
                } catch let failure as LumiereError {
                    if case .decoding = failure {} else { Issue.record("Expected an incomplete stream") }
                }
            }
        }
    }

    @Test func usageWithRepeatedSingleChoiceFinishAlsoRemainsCompatible() async throws {
        let finish = #"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#
        let trailer = #"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}],"usage":{"completion_tokens":1}}"#
        for rich in [false, true] {
            let r = try await collect([start, finish, trailer, "[DONE]"], rich: rich)
            #expect(r.text == ["base"] && r.finished && r.tokens == 1 && r.cut == nil && r.requests == 1)
        }
    }
}
