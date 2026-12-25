import Testing
import LumiereProviders
@testable import LumiereRuntime

@Suite("Incomplete model responses")
struct GenerationCutOffTests {
    @Test(arguments: [true, false, nil] as [Bool?])
    func streamEnd(_ wasCut: Bool?) async throws {
        let upstream = AsyncThrowingStream<GenerationEvent, Error> { continuation in
            continuation.yield(.textDelta("partial"))
            continuation.yield(.finished(.init(model: "fixture", total: .zero, wasCut: wasCut)))
            continuation.finish()
        }
        let guarded = TextModelWait.guarding(
            upstream, limits: .default, providerID: "fixture", providerName: "Fixture", round: 0, report: nil
        )
        var text = ""
        var finished = false
        var cut = false
        do {
            for try await event in guarded {
                switch event {
                case let .textDelta(value): text += value
                case .finished: finished = true
                }
            }
        } catch is GenerationCutOff {
            cut = true
        }
        #expect(text == "partial")
        #expect(finished == (wasCut != true))
        #expect(cut == (wasCut == true))
    }

    @Test func noRetryForCut() {
        #expect(!TextModelRetry.isLate(GenerationCutOff()))
        #expect(SpokenMessages.textModelFailure(GenerationCutOff(), preferredLanguages: ["pt-PT"]) != nil)
    }
}
