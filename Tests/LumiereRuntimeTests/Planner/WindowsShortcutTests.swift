import Testing
import LumiereCore
import LumiereProviders
@testable import LumiereRuntime

/// Upstream af1296e, imported narrowly: only Ctrl+Home/Ctrl+End are read by the canonical
/// name the safety gate already knows. Other shortcuts keep Lumiere's existing names, so
/// confirmation policy does not change wholesale.
@Suite struct WindowsShortcutTests {
    private typealias Fixtures = PlannerTestFixtures

    private func pressed(_ line: String, isWindows: Bool) async throws -> [Action?] {
        let parser = StreamingPlanParser(configuration: StreamingPlanParserConfiguration(isWindows: isWindows))
        let steps = try await Fixtures.collect(parser.parse(
            Fixtures.throwingGenerationStream([.textDelta(line + "\ndone"), .finished(Fixtures.usage())]), snapshot: Fixtures.snapshot()
        ))
        return Fixtures.actions(from: steps).map(\.action)
    }

    @Test(arguments: [
        ("press ctrl+home", "press cmd+up"),
        ("press ctrl+end", "press cmd+down"),
        // Narrow import: shifted and in-app Ctrl chords are not rewritten.
        ("press ctrl+shift+home", "press ctrl+shift+home"),
        ("press ctrl+shift+end", "press ctrl+shift+end"),
        ("press ctrl+m", "press ctrl+m"),
        ("press ctrl+h", "press ctrl+h"),
        ("press cmd+s", "press cmd+s"),
    ])
    func windowsStartAndEndAreReadByTheirCanonicalName(_ written: String, _ read: String) async throws {
        #expect(try await pressed(written, isWindows: true) == [Action(line: read)])
    }

    @Test(arguments: [false, true])
    func guardedStreamCannotReleaseShortcutWhenCut(_ reportsCut: Bool) async throws {
        var configuration = StreamingPlanParserConfiguration(isWindows: true)
        configuration.waitsForProviderEnd = true
        let parser = StreamingPlanParser(configuration: configuration)
        var events: [GenerationEvent] = [.textDelta("press ctrl+home\ndone\n")]
        if reportsCut {
            var usage = Fixtures.usage()
            usage.wasCut = true
            events.append(.finished(usage))
        }
        var released = [ActionStep]()
        do {
            for try await step in parser.parse(Fixtures.throwingGenerationStream(events), snapshot: Fixtures.snapshot()) {
                if case let .action(action) = step { released.append(action) }
            }
            Issue.record("Incomplete generation must fail closed")
        } catch is GenerationCutOff {}
        #expect(released.isEmpty)
    }

    @Test func outsideWindowsControlStaysControl() async throws {
        #expect(try await pressed("press ctrl+home", isWindows: false) == [Action(line: "press ctrl+home")])
        #expect(try await pressed("press ctrl+end", isWindows: false) == [Action(line: "press ctrl+end")])
    }
}
