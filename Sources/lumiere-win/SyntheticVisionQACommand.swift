import Foundation
import LumiereRuntime

/// Intentionally never accepts a model, endpoint, path or executable. Read only caller-supplied JSON on stdin.
func syntheticVisionQA(_ arguments: [String]) throws -> Int {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    func emit<T: Encodable>(_ value: T) throws {
        FileHandle.standardOutput.write(try encoder.encode(value))
        FileHandle.standardOutput.write(Data([10]))
    }

    switch arguments {
    case ["fixtures"]:
        try emit(SyntheticVisionQA.cards())
    case ["demo"]:
        try emit(["synthetic-replies-not-model-results": try SyntheticVisionQA.score(SyntheticVisionQA.exampleAnswers)])
    case ["grounding"]:
        let result = SyntheticVisionQA.groundingReport()
        try emit(result)
        return result.failed == 0 ? 0 : 1
    case ["score"]:
        var bytes = Data()
        let limit = 16_384
        while bytes.count <= limit {
            let part = FileHandle.standardInput.readData(ofLength: min(4096, limit + 1 - bytes.count))
            if part.isEmpty { break }
            bytes.append(part)
        }
        guard bytes.count <= limit else { throw CLIError(description: "vision-qa: maximum input is 16 KiB") }
        do {
            let answers = try JSONDecoder().decode([SyntheticVisionQA.Answer].self, from: bytes)
            try emit(SyntheticVisionQA.score(answers))
        } catch { throw CLIError(description: "vision-qa: invalid JSON, coordinates or fixture IDs") }
    default:
        throw CLIError(description: "usage: vision-qa fixtures | demo | grounding | score (JSON answers on stdin)")
    }
    return 0
}
