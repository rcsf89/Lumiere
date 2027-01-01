import Testing
@testable import LumiereProviders

@Suite("Exact fragmented tool arguments")
struct ToolCallAccumulatorFragmentTests {
    @Test func interleavedFragmentedCallsPreserveExactBytesOrderAndSingleFinalization() throws {
        let parts = ["漢", "\u{301}", "\u{0000}", "🚀", "e\u{301}", "\\", "\n"]
        var current = ToolCallAccumulator()
        for id in [5, 1, 3] { current.append(.init(index: id, name: "fixture\(id)")) }
        var expected = [Int: [UInt8]]()
        for i in 0..<512 {
            let id = [1, 3, 5][i % 3], part = parts[i % parts.count]
            current.append(.init(index: id, argumentsDelta: part))
            expected[id, default: []].append(contentsOf: part.utf8)
        }
        var fork = current
        current.append(.init(index: 3, id: "latest", name: "", argumentsDelta: "!"))
        let pendingReceipt = fork.finalize(index: 3)
        var original3 = try #require(pendingReceipt)
        #expect(Array(original3.argumentsJSON.utf8) == expected[3])
        original3.argumentsJSON = "irrelevant" // Mutating a returned copy cannot change another entry.
        #expect(fork.finalize(index: 3) == nil)
        expected[3, default: []].append(33)
        let receipts = current.finalizeAll()
        #expect(receipts.map(\.id) == ["call_1", "latest", "call_5"])
        #expect(zip(receipts, [1, 3, 5]).allSatisfy { Array($0.0.argumentsJSON.utf8) == expected[$0.1] })
        #expect(current.finalizeAll().isEmpty && !current.hasPending)
        #expect(fork.finalizeAll().map(\.id) == ["call_1", "call_5"])
        var empty = ToolCallAccumulator()
        empty.append(.init(index: 0, name: "fixture"))
        #expect(empty.finalize(index: 0)?.argumentsJSON == "{}")
    }
}
