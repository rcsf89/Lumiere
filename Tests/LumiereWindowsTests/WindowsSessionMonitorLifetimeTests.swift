import Testing
@testable import LumiereWindows

@Suite("Windows session-owned event monitor")
struct WindowsSessionMonitorLifetimeTests {
    @Test func retiredSessionRejectsLateStartup() {
        let old = WindowsSessionMonitorLifetime()
        old.retire()
        #expect(old.start { Issue.record("A retired monitor ran") } == nil)
    }

    @Test func stopCancelsOnlyItsOwnMonitorAndCannotBeReversed() async throws {
        let old = WindowsSessionMonitorLifetime(), next = WindowsSessionMonitorLifetime()
        let (oldEvents, oldWriter) = AsyncStream<Void>.makeStream()
        let (newEvents, newWriter) = AsyncStream<Void>.makeStream()
        defer { oldWriter.finish(); newWriter.finish() }
        let first = try #require(old.start { for await _ in oldEvents {} })
        let second = try #require(next.start { for await _ in newEvents {} })
        #expect(old.start { Issue.record("A duplicate monitor ran") } == nil)
        old.retire()
        old.retire()
        #expect(first.isCancelled)
        #expect(!second.isCancelled)
        #expect(old.start { Issue.record("A stopped monitor restarted") } == nil)
        next.retire()
        #expect(second.isCancelled)
        oldWriter.finish()
        newWriter.finish()
        await first.value
        await second.value
    }
}
